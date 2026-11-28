#include "CMultitouchShim.h"

#include <ApplicationServices/ApplicationServices.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>


/* ------------------------------------------------------------------ */
/* 私有 AX 窗口 ID 映射：只允许在这一层出现 _AXUIElementGetWindow。      */
/* ------------------------------------------------------------------ */

typedef AXError (*SoulTouchAXWindowIDFn)(AXUIElementRef, CGWindowID *);

static SoulTouchAXWindowIDFn g_ax_window_id = NULL;
static void *g_ax_framework = NULL;
static pthread_once_t g_ax_once = PTHREAD_ONCE_INIT;

static void load_ax_window_id(void) {
    const char *paths[] = {
        "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices",
        "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices",
        NULL,
    };
    for (int i = 0; paths[i]; i++) {
        g_ax_framework = dlopen(paths[i], RTLD_LAZY | RTLD_LOCAL);
        if (!g_ax_framework) continue;
        void *symbol = dlsym(g_ax_framework, "_AXUIElementGetWindow");
        if (symbol) {
            memcpy(&g_ax_window_id, &symbol, sizeof(g_ax_window_id));
            return;
        }
        dlclose(g_ax_framework);
        g_ax_framework = NULL;
    }
}

bool soultouch_ax_window_id_available(void) {
    pthread_once(&g_ax_once, load_ax_window_id);
    return g_ax_window_id != NULL;
}

int32_t soultouch_ax_window_id(AXUIElementRef element, uint32_t *windowID) {
    if (!element || !windowID) return -1;
    if (!soultouch_ax_window_id_available()) return -2;
    CGWindowID value = 0;
    AXError error = g_ax_window_id(element, &value);
    if (error != kAXErrorSuccess) return (int32_t)error;
    if (value == 0) return -3;
    *windowID = (uint32_t)value;
    return 0;
}

/*
 * Apple 私有 MultitouchSupport 的当前 MTTouch 布局（arm64，88 字节）。
 * 字段名参考 OpenMultitouchSupport 的 OpenMTInternal.h；下面的 static assert
 * 会在布局变化时直接编译失败，而不是悄悄读错坐标。
 */
typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;
    int32_t finger_id;
    int32_t hand_id;
    MTVector normalized;
    float total;
    float pressure;
    float angle;
    float major_axis;
    float minor_axis;
    MTVector absolute;
    int32_t field14;
    int32_t field15;
    float density;
} MTFingerRaw;

_Static_assert(offsetof(MTFingerRaw, state) == 20, "MTTouch.state moved");
_Static_assert(offsetof(MTFingerRaw, normalized) == 32, "MTTouch.normalized moved");
_Static_assert(offsetof(MTFingerRaw, absolute) == 68, "MTTouch.absolute moved");
_Static_assert(sizeof(MTFingerRaw) == 96, "MTTouch size changed");

typedef void *MTDeviceRef;
typedef void (*MTFrameCallbackFunction)(MTDeviceRef, MTFingerRaw *, int, double, int);

typedef CFArrayRef (*MTDeviceCreateListFn)(void);
typedef void (*MTRegisterContactFrameCallbackFn)(MTDeviceRef, MTFrameCallbackFunction);
typedef void (*MTUnregisterContactFrameCallbackFn)(MTDeviceRef, MTFrameCallbackFunction);
typedef int32_t (*MTDeviceStartFn)(MTDeviceRef, int);
typedef int32_t (*MTDeviceStopFn)(MTDeviceRef);
typedef int32_t (*MTDeviceGetDeviceIDFn)(MTDeviceRef, uint64_t *);

#define SOULTOUCH_MAX_DEVICES 8
#define SOULTOUCH_MAX_FINGERS 32

static void *g_framework = NULL;
static MTDeviceCreateListFn g_create_list = NULL;
static MTRegisterContactFrameCallbackFn g_register = NULL;
static MTUnregisterContactFrameCallbackFn g_unregister = NULL;
static MTDeviceStartFn g_start = NULL;
static MTDeviceStopFn g_stop = NULL;
static MTDeviceGetDeviceIDFn g_get_device_id = NULL;

static MTDeviceRef g_devices[SOULTOUCH_MAX_DEVICES];
static int32_t g_device_count = 0;
static bool g_running = false;
static SoulTouchFrameCallback g_callback = NULL;
static void *g_context = NULL;
static char g_error[512];

static void set_error(const char *message) {
    snprintf(g_error, sizeof(g_error), "%s", message ? message : "");
}

static bool load_symbol(void *handle, const char *name, void **out) {
    void *symbol = dlsym(handle, name);
    if (!symbol) {
        snprintf(g_error, sizeof(g_error), "dlsym(%s) failed: %s", name, dlerror());
        return false;
    }
    *out = symbol;
    return true;
}

static bool load_framework(void) {
    if (g_framework) return true;

    const char *paths[] = {
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/Versions/A/MultitouchSupport",
        NULL,
    };
    for (int i = 0; paths[i]; i++) {
        g_framework = dlopen(paths[i], RTLD_LAZY | RTLD_LOCAL);
        if (g_framework) break;
    }
    if (!g_framework) {
        set_error(dlerror());
        return false;
    }

    void *p = NULL;
    if (!load_symbol(g_framework, "MTDeviceCreateList", &p)) return false;
    memcpy(&g_create_list, &p, sizeof(g_create_list));
    if (!load_symbol(g_framework, "MTRegisterContactFrameCallback", &p)) return false;
    memcpy(&g_register, &p, sizeof(g_register));
    if (!load_symbol(g_framework, "MTUnregisterContactFrameCallback", &p)) return false;
    memcpy(&g_unregister, &p, sizeof(g_unregister));
    if (!load_symbol(g_framework, "MTDeviceStart", &p)) return false;
    memcpy(&g_start, &p, sizeof(g_start));
    if (!load_symbol(g_framework, "MTDeviceStop", &p)) return false;
    memcpy(&g_stop, &p, sizeof(g_stop));

    /* 设备 ID 只用于日志，拿不到也不阻塞。 */
    if (load_symbol(g_framework, "MTDeviceGetDeviceID", &p)) {
        memcpy(&g_get_device_id, &p, sizeof(g_get_device_id));
    } else {
        g_error[0] = '\0';
    }
    return true;
}

static void frame_callback(MTDeviceRef device, MTFingerRaw *touches, int count, double timestamp, int frame) {
    SoulTouchFrameCallback callback = g_callback;
    if (!callback || !touches || count <= 0) return;

    int32_t copied = count > SOULTOUCH_MAX_FINGERS ? SOULTOUCH_MAX_FINGERS : (int32_t)count;
    SoulTouchFinger fingers[SOULTOUCH_MAX_FINGERS];
    for (int32_t i = 0; i < copied; i++) {
        fingers[i].identifier = touches[i].identifier;
        fingers[i].state = touches[i].state;
        fingers[i].x = touches[i].normalized.position.x;
        fingers[i].y = touches[i].normalized.position.y;
        fingers[i].total = touches[i].total;
        fingers[i].pressure = touches[i].pressure;
        fingers[i].major_axis = touches[i].major_axis;
        fingers[i].minor_axis = touches[i].minor_axis;
        fingers[i].angle = touches[i].angle;
    }

    int32_t device_id = 0;
    if (g_get_device_id) {
        uint64_t raw_id = 0;
        if (g_get_device_id(device, &raw_id) == 0) device_id = (int32_t)raw_id;
    }

    callback(g_context, device_id, fingers, copied, timestamp, frame);
}

bool soultouch_mt_available(void) {
    return load_framework();
}

const char *soultouch_mt_last_error(void) {
    return g_error;
}

int32_t soultouch_mt_device_count(void) {
    if (!load_framework()) return -1;
    CFArrayRef list = g_create_list();
    if (!list) {
        set_error("MTDeviceCreateList returned null");
        return -1;
    }
    CFIndex count = CFArrayGetCount(list);
    CFRelease(list);
    return (int32_t)count;
}

int32_t soultouch_mt_start(SoulTouchFrameCallback callback, void *context) {
    if (!callback) {
        set_error("callback is null");
        return -1;
    }
    if (g_running) {
        set_error("already running");
        return -2;
    }
    if (!load_framework()) return -3;

    CFArrayRef list = g_create_list();
    if (!list) {
        set_error("MTDeviceCreateList returned null");
        return -4;
    }

    g_callback = callback;
    g_context = context;
    g_device_count = 0;

    CFIndex count = CFArrayGetCount(list);
    for (CFIndex i = 0; i < count && g_device_count < SOULTOUCH_MAX_DEVICES; i++) {
        MTDeviceRef device = (MTDeviceRef)CFArrayGetValueAtIndex(list, i);
        if (!device) continue;

        CFRetain(device);
        g_register(device, frame_callback);
        if (g_start(device, 0) != 0) {
            g_unregister(device, frame_callback);
            CFRelease(device);
            continue;
        }
        g_devices[g_device_count++] = device;
    }
    CFRelease(list);

    if (g_device_count == 0) {
        g_callback = NULL;
        g_context = NULL;
        set_error("no multitouch device could be started");
        return -5;
    }

    g_running = true;
    set_error("");
    return 0;
}

void soultouch_mt_stop(void) {
    g_callback = NULL;
    g_context = NULL;
    for (int32_t i = 0; i < g_device_count; i++) {
        MTDeviceRef device = g_devices[i];
        if (!device) continue;
        g_unregister(device, frame_callback);
        g_stop(device);
        CFRelease(device);
    }
    g_device_count = 0;
    g_running = false;
}