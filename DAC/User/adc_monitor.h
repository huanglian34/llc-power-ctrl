#ifndef __ADC_MONITOR_H__
#define __ADC_MONITOR_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* ADC 通道在 DMA 缓冲区中的索引（与 CubeMX ADC1 Rank 1~6 一一对应） */
typedef enum
{
    ADC_CH_VOUT = 0,    /* PA7 / IN7: MCU_ADC_V (输出电压 1/25 分压) */
    ADC_CH_DAC_CV,      /* PA5 / IN5: DAC_CV    (CV 设定电压回采) */
    ADC_CH_IOUT,        /* PA6 / IN6: MCU_ADC_A (INA180 电流放大输出) */
    ADC_CH_DAC_CC,      /* PA4 / IN4: DAC_CC    (CC 设定电压回采) */
    ADC_CH_TEMP_A,      /* PB0 / IN8: TEMP_A    (MF52B103F3950L060, 10kΩ B25/50=3950) */
    ADC_CH_TEMP_B,      /* PB1 / IN9: TEMP_B    (MF52B103F3950L060, 10kΩ B25/50=3950) */
    ADC_CH_COUNT
} AdcChannel_t;

/* 硬件标定参数（可按实测板卡微调） */
#define ADC_VDDA_MV                 3300U   /* VDDA 参考电压 (mV) */
#define ADC_VOUT_DIV_NUM            25U     /* 输出电压分压比分子: (120k+120k+10k)/10k = 25 */
#define ADC_VOUT_DIV_DEN            1U

/* 电流灵敏度 (uV/mA，即 mV/A)：
 *   INA180A1 (20V/V) + 5mΩ (0.01Ω||0.01Ω) -> 100 mV/A
 *   INA180A2 (50V/V) + 5mΩ                -> 250 mV/A
 */
#define ADC_ISENSE_MV_PER_A         100U

/* NTC 异常温度标记 (0.1°C) */
#define ADC_TEMP_INVALID            (-999)

typedef struct
{
    uint16_t raw[ADC_CH_COUNT];     /* 滤波后的 12-bit ADC 原始值 */
    uint32_t vout_mv;               /* 输出电压 (mV) */
    uint32_t iout_ma;               /* 输出电流 (mA) */
    uint16_t dac_cv_mv;             /* DAC_CV 回采电压 (mV) */
    uint16_t dac_cc_mv;             /* DAC_CC 回采电压 (mV) */
    int16_t  temp_a_01c;            /* 温度 A (0.1°C，例如 253 = 25.3°C；异常时 ADC_TEMP_INVALID) */
    int16_t  temp_b_01c;            /* 温度 B (0.1°C) */
    uint16_t isense_zero_raw;       /* 电流通道空载零偏 ADC 原始值 */
} AdcMeasure_t;

void                ADC_Monitor_Init(void);
void                ADC_Monitor_Process(void);   /* 建议主循环周期调用（内部 10ms 节拍） */
void                ADC_Monitor_CalibrateCurrentZero(void);
const AdcMeasure_t *ADC_Monitor_GetData(void);
int16_t             ADC_Monitor_GetMaxTemp01C(void);

/* 运行时标定参数读写 */
uint16_t            ADC_Monitor_GetVddaMv(void);
uint8_t             ADC_Monitor_SetVddaMv(uint16_t vdda_mv);
uint16_t            ADC_Monitor_GetIsenseMvPerA(void);
uint8_t             ADC_Monitor_SetIsenseMvPerA(uint16_t mv_per_a);

#ifdef __cplusplus
}
#endif

#endif /* __ADC_MONITOR_H__ */
