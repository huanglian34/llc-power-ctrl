#ifndef __POWER_CTRL_H__
#define __POWER_CTRL_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* 恒压环路硬件标定参数 (R121=100k, R129=6.8k, R128=6.2k): VOUT = 79.603 - 16.1323 * V_DAC_CV */
#define POWER_VOUT_MAX_MV           79603U  /* DAC_CV = 0.000V 时理论最高输出电压 (mV) */
#define POWER_VOUT_MIN_MV           39272U  /* DAC_CV = 2.500V 时理论最低输出电压 (mV) */
#define POWER_VOUT_SLOPE_X10000     161323U /* 16.1323 * 10000 */

/* 恒流环路硬件标定参数: V_IREF = 0.9912 * V_DAC_CC + 0.0177 V */
#define POWER_IREF_OFFSET_01MV      177U    /* 17.7 mV 硬件分压偏置 (0.1mV) */
#define POWER_IREF_GAIN_X10000      9912U   /* 0.9912 * 10000 */

/* 软件保护默认阈值与去抖时间 */
#define POWER_OVP_LIMIT_MV          83000U  /* 软件过压保护阈值: 83.0 V (硬件 U31 OVP 需同步调高) */
#define POWER_OCP_LIMIT_MA          28000U  /* 软件过流保护阈值: 28.0 A */
#define POWER_OTP_LIMIT_01C         850     /* 软件过温保护阈值: 85.0 °C */
#define POWER_PROTECT_DEBOUNCE_MS   100U    /* 连续超限去抖时间 (ms) */
#define POWER_DAC_SETTLE_MS         100U    /* 开机前等待 PWM-DAC 2阶RC 稳定时间 (ms) */

typedef enum
{
    POWER_STATE_STANDBY = 0,    /* 待机：MCU_BLK = HIGH (LLC 关断) */
    POWER_STATE_SOFT_START,     /* 等待 DAC 滤波稳定后再释放 MCU_BLK */
    POWER_STATE_RUNNING,        /* 运行：MCU_BLK = LOW (LLC 使能) */
    POWER_STATE_FAULT           /* 保护锁存：MCU_BLK = HIGH，需 CLEAR 清除 */
} PowerState_t;

/* 故障位掩码 */
#define POWER_FAULT_NONE            0x00U
#define POWER_FAULT_OVP             0x01U
#define POWER_FAULT_OCP             0x02U
#define POWER_FAULT_OTP             0x04U

void         Power_Init(void);
void         Power_Process(void);

uint8_t      Power_Enable(void);            /* 请求开启 LLC（故障状态下拒绝，返回 0） */
void         Power_Disable(void);           /* 立即关闭 LLC 进入待机 */
void         Power_ClearFault(void);        /* 清除故障锁存回到待机 */

void         Power_SetTargetVoutMv(uint32_t vout_mv);
void         Power_SetTargetIoutMa(uint32_t iout_ma);

PowerState_t Power_GetState(void);
uint8_t      Power_GetFaultFlags(void);
uint8_t      Power_IsCcMode(void);
uint32_t     Power_GetMaxIoutMa(void);

/* 运行时保护阈值读写 */
uint32_t     Power_GetOvpLimitMv(void);
uint8_t      Power_SetOvpLimitMv(uint32_t mv);
uint32_t     Power_GetOcpLimitMa(void);
uint8_t      Power_SetOcpLimitMa(uint32_t ma);
int16_t      Power_GetOtpLimit01C(void);
uint8_t      Power_SetOtpLimit01C(int16_t t_01c);

#ifdef __cplusplus
}
#endif

#endif /* __POWER_CTRL_H__ */
