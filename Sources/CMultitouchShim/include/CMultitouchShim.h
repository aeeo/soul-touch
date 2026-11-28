#ifndef CMULTITOUCHSHIM_H
#define CMULTITOUCHSHIM_H

/*
 * SoulTouch 的私有 MultitouchSupport 桥。
 *
 * 只有这一层允许出现 Apple 私有 API 与裸结构体布局；Swift 侧只看到下面这个
 * 稳定的 SoulTouchFinger 结构。回调运行在 MultitouchSupport 自己的线程上，
 * 调用方必须自己决定怎么跳回主线程。
 */

#include <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int32_t identifier;
    int32_t state;       /* 3 = make touch, 4 = touching, 5 = break touch */
    float x;             /* normalized 0..1，相对触控板表面 */
    float y;
    float total;
    float pressure;
    float major_axis;
    float minor_axis;
    float angle;
} SoulTouchFinger;

typedef void (*SoulTouchFrameCallback)(void *context,
                                      int32_t device_id,
                                      const SoulTouchFinger *fingers,
                                      int32_t count,
                                      double timestamp,
                                      int32_t frame);

/* 框架能否加载（不启动设备）。 */
bool soultouch_mt_available(void);

/* 最近一次失败原因；成功路径返回空字符串。 */
const char *soultouch_mt_last_error(void);

/* 当前系统上的 multitouch 设备数量；-1 表示框架不可用。 */
int32_t soultouch_mt_device_count(void);

/* 注册回调并启动全部设备。0 成功。 */
int32_t soultouch_mt_start(SoulTouchFrameCallback callback, void *context);

/* 停止并注销全部设备；可重复调用。 */
void soultouch_mt_stop(void);

/* 私有 _AXUIElementGetWindow 是否可用。 */
bool soultouch_ax_window_id_available(void);

/* 把 AX 窗口映射成 CGWindowID；0 成功，非 0 失败。 */
int32_t soultouch_ax_window_id(AXUIElementRef element, uint32_t *windowID);

#ifdef __cplusplus
}
#endif

#endif /* CMULTITOUCHSHIM_H */