#ifndef __FAN_CTRL_H__
#define __FAN_CTRL_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* 自动温控曲线参数 (0.1°C / 占空比 %) */
#define FAN_TEMP_STOP_01C       350     /* 35.0°C 以下停转（迟滞下限） */
#define FAN_TEMP_START_01C      400     /* 40.0°C 以上起转（迟滞上限） */
#define FAN_TEMP_FULL_01C       700     /* 70.0°C 以上 100% 满速 */
#define FAN_DUTY_MIN_PCT        30U     /* 起转最小占空比 (%) */
#define FAN_DUTY_MAX_PCT        100U    /* 最大占空比 (%) */

typedef enum
{
    FAN_MODE_AUTO = 0,
    FAN_MODE_MANUAL
} FanMode_t;

void      Fan_Init(void);
void      Fan_Process(void);
void      Fan_SetAuto(void);
void      Fan_SetManualDuty(uint8_t duty_pct);
FanMode_t Fan_GetMode(void);
uint8_t   Fan_GetDutyPct(void);

#ifdef __cplusplus
}
#endif

#endif /* __FAN_CTRL_H__ */
