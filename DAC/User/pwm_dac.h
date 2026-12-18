#ifndef __PWM_DAC_H__
#define __PWM_DAC_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* 硬件与 PWM 参数定义 */
#define PWM_DAC_VREF_MV         2500U   /* 外部基准 V_REF 电压 (mV，TL431 = 2.50V，可按实测微调) */
#define PWM_DAC_ARR             2499U   /* TIM1 ARR: 72MHz / 2500 = 28.8kHz，1 硬件计数 = 1mV */
#define PWM_DAC_PERIOD          (PWM_DAC_ARR + 1U)
#define PWM_DAC_INVERT_OUTPUT   1U      /* 1: 外部推挽反相级(LOW 极性补偿); 0: 同相 */

/* 一阶 Sigma-Delta 抖动超分倍数 (TIM1_CH1->DMA1_Ch2, TIM1_CH2->DMA1_Ch3，0% CPU 占用)：10 倍 -> 0.1mV 步进 */
#define PWM_DAC_DITHER_SCALE    10U
#define PWM_DAC_VREF_01MV       (PWM_DAC_VREF_MV * PWM_DAC_DITHER_SCALE)

/* 通道定义（与原理图一致：PA8=PWM_CV, PA9=PWM_CC） */
#define PWM_DAC_CH_CV           0U      /* PA8: TIM1_CH1 -> PWM_CV */
#define PWM_DAC_CH_CC           1U      /* PA9: TIM1_CH2 -> PWM_CC */
#define PWM_DAC_CH_COUNT        2U

/* 线性校准参数默认与合法范围: V_cmd = V_target * gain_x10000 / 10000 + offset_01mv */
/* 出厂默认补偿（未执行 Flash 校准的新板卡上电及恢复默认时直接使用） */
#define PWM_DAC_CV_GAIN_DEFAULT     10099U  /* CV 默认增益 (1.0106) */
#define PWM_DAC_CV_OFFSET_DEFAULT   (-12)   /* CV 默认零偏 (-1.6 mV, 单位 0.1mV) */
#define PWM_DAC_CC_GAIN_DEFAULT     10099U  /* CC 默认增益 (1.0106) */
#define PWM_DAC_CC_OFFSET_DEFAULT   (-16)   /* CC 默认零偏 (-1.6 mV, 单位 0.1mV) */

#define PWM_DAC_GAIN_MIN            8500U   /* 0.8500 (-15%) */
#define PWM_DAC_GAIN_MAX            11500U  /* 1.1500 (+15%) */
#define PWM_DAC_OFFSET_MIN          (-2000) /* -200.0 mV (单位 0.1mV) */
#define PWM_DAC_OFFSET_MAX          (2000)  /* +200.0 mV (单位 0.1mV) */

void     PWM_DAC_Init(void);
void     PWM_DAC_SetVoltage01Mv(uint8_t ch, uint16_t v_01mv);
void     PWM_DAC_SetRawVoltage01Mv(uint8_t ch, uint16_t v_01mv);
void     PWM_DAC_SetVoltageMv(uint8_t ch, uint16_t mv);
void     PWM_DAC_SetDutyPermille(uint8_t ch, uint16_t permille);

uint16_t PWM_DAC_GetVoltage01Mv(uint8_t ch);
uint16_t PWM_DAC_GetVoltageMv(uint8_t ch);
uint16_t PWM_DAC_GetDutyBp(uint8_t ch); /* 返回 0 ~ 10000 (0.00% ~ 100.00%) */

/* 线性校准参数读写（设置后立即按当前目标值刷新输出） */
uint8_t  PWM_DAC_SetGainX10000(uint8_t ch, uint16_t gain_x10000);
uint16_t PWM_DAC_GetGainX10000(uint8_t ch);
uint8_t  PWM_DAC_SetOffset01Mv(uint8_t ch, int16_t offset_01mv);
int16_t  PWM_DAC_GetOffset01Mv(uint8_t ch);
void     PWM_DAC_ResetCalib(void);

#ifdef __cplusplus
}
#endif

#endif /* __PWM_DAC_H__ */
