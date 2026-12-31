#ifndef __POWER_CTRL_H__
#define __POWER_CTRL_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* 恒压环路硬件标定参数 (R121=100k, R129=6.8k, R128=6.2k): VOUT = 79.603 - 16.1323 * V_DAC_CV */
#define POWER_VOUT_NOM_MAX_MV       79603U  /* DAC_CV = 0.000V 时理论换算截距 (mV，仅用于未建表时的公式) */
#define POWER_VOUT_MAX_MV           77000U  /* 硬件允许最高输出电压上限: 77.0 V (mV) */
#define POWER_VOUT_MIN_MV           39272U  /* DAC_CV = 2.500V 时理论最低输出电压 (mV) */
#define POWER_VOUT_SLOPE_X10000     161323U /* 16.1323 * 10000 */

/* 恒流环路硬件标定参数: V_IREF = 0.9912 * V_DAC_CC + 0.0177 V */
#define POWER_IREF_OFFSET_01MV      177U    /* 17.7 mV 硬件分压偏置 (0.1mV) */
#define POWER_IREF_GAIN_X10000      9912U   /* 0.9912 * 10000 */

/* 软件保护默认阈值与去抖时间 */
#define POWER_OVP_LIMIT_MV          80000U  /* 软件过压保护阈值: 80.0 V (高于 77V 硬件上限 3V 裕量) */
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

/* 输出电压多点分段校准表配置与合法性约束 */
#define POWER_VOUT_CAL_MAX_POINTS   16U     /* 最多支持 16 个校准点 */
#define POWER_VOUT_CAL_MIN_STEP_MV  500U    /* 相邻校准点最小电压间隔 0.5 V */
#define POWER_VOUT_CAL_V_MIN_MV     30000U  /* 单点实测电压合法下限 30.0 V */
#define POWER_VOUT_CAL_V_MAX_MV     80000U  /* 单点实测电压合法上限 80.0 V */
#define POWER_VOUT_CAL_SLOPE_MIN    90000U  /* 局部斜率下限 9.0000 V/V (适配高压端轻微饱和收窄) */
#define POWER_VOUT_CAL_SLOPE_MAX    210000U /* 局部斜率上限 21.0000 V/V */

typedef struct
{
    uint32_t vout_mv;   /* 高精度仪表实测输出电压 (mV)，严格递增 */
    uint16_t dac_01mv;  /* 对应的原始 DAC_CV 设定值 (0.1mV)，严格递减 */
    uint16_t adc_raw;   /* 该挡位对应的 ADC_CH_VOUT 滤波原始值 (0~4095，0=未采集回退公式) */
} PowerVoutCalPoint_t;

void         Power_Init(void);
void         Power_Process(void);

uint8_t      Power_Enable(void);            /* 请求开启 LLC（故障状态下拒绝，返回 0） */
void         Power_Disable(void);           /* 立即关闭 LLC 进入待机 */
void         Power_ClearFault(void);        /* 清除故障锁存回到待机 */

void         Power_SetTargetVoutMv(uint32_t vout_mv);
void         Power_SetTargetIoutMa(uint32_t iout_ma);
uint32_t     Power_GetTargetVoutMv(void);
uint32_t     Power_GetTargetIoutMa(void);

PowerState_t Power_GetState(void);
uint8_t      Power_GetFaultFlags(void);
uint8_t      Power_IsCcMode(void);
uint32_t     Power_GetMaxIoutMa(void);

/* 输出电压多点分段校准表管理接口 */
uint8_t      Power_VoutCal_ValidateTable(const PowerVoutCalPoint_t *pts, uint8_t count);
uint8_t      Power_VoutCal_StagePoint(uint8_t idx, uint8_t total_count, uint32_t vout_mv, uint16_t dac_01mv, uint16_t adc_raw);
uint8_t      Power_VoutCal_CommitStaging(void);
uint8_t      Power_VoutCal_LoadTable(const PowerVoutCalPoint_t *pts, uint8_t count);
void         Power_VoutCal_Reset(void);
uint8_t      Power_VoutCal_GetCount(void);
uint8_t      Power_VoutCal_GetPoint(uint8_t idx, PowerVoutCalPoint_t *out);
uint8_t      Power_VoutCal_AdcRawToMv(uint16_t adc_raw, uint32_t *out_mv);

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
