#include "pwm_dac.h"
#include "tim.h"

typedef struct
{
    uint16_t target_01mv;
    uint16_t base_ccr;
    uint8_t  frac;
} PwmDacChannel_t;

/* PWM DAC 状态与 TIM1 DMA Burst 循环表: [周期索引][0=CCR1(CV), 1=CCR2(CC)] */
static PwmDacChannel_t   s_ch[PWM_DAC_CH_COUNT] = {0};
static volatile uint16_t s_dma_buf[PWM_DAC_DITHER_SCALE][PWM_DAC_CH_COUNT] = {0};

/* 使用一阶 Sigma-Delta 算法生成该通道 10 个周期的 CCR 序列写入 DMA 循环缓冲区 */
static void update_dma_pattern(uint8_t ch, uint16_t base, uint8_t frac)
{
    uint8_t acc = 0U;

    for (uint8_t i = 0U; i < PWM_DAC_DITHER_SCALE; i++)
    {
        uint16_t ccr = base;
        acc = (uint8_t)(acc + frac);
        if (acc >= PWM_DAC_DITHER_SCALE)
        {
            acc = (uint8_t)(acc - PWM_DAC_DITHER_SCALE);
            ccr++;
        }
        s_dma_buf[i][ch] = ccr;
    }
}

void PWM_DAC_SetVoltage01Mv(uint8_t ch, uint16_t v_01mv)
{
    if (ch >= PWM_DAC_CH_COUNT)
    {
        return;
    }

    if (v_01mv > PWM_DAC_VREF_01MV)
    {
        v_01mv = PWM_DAC_VREF_01MV;
    }

    uint32_t total_sub = ((uint32_t)v_01mv * PWM_DAC_PERIOD * PWM_DAC_DITHER_SCALE
                          + PWM_DAC_VREF_01MV / 2U) / PWM_DAC_VREF_01MV;
    uint16_t base = (uint16_t)(total_sub / PWM_DAC_DITHER_SCALE);
    uint8_t  frac = (uint8_t)(total_sub % PWM_DAC_DITHER_SCALE);

    if (base >= PWM_DAC_PERIOD)
    {
        base = PWM_DAC_PERIOD;
        frac = 0U;
    }

    s_ch[ch].target_01mv = v_01mv;
    s_ch[ch].base_ccr = base;
    s_ch[ch].frac = frac;

    update_dma_pattern(ch, base, frac);
}

void PWM_DAC_SetVoltageMv(uint8_t ch, uint16_t mv)
{
    if (mv > PWM_DAC_VREF_MV)
    {
        mv = PWM_DAC_VREF_MV;
    }
    PWM_DAC_SetVoltage01Mv(ch, (uint16_t)(mv * 10U));
}

void PWM_DAC_SetDutyPermille(uint8_t ch, uint16_t permille)
{
    if (permille > 1000U)
    {
        permille = 1000U;
    }
    uint16_t v_01mv = (uint16_t)(((uint32_t)permille * PWM_DAC_VREF_01MV + 500U) / 1000U);
    PWM_DAC_SetVoltage01Mv(ch, v_01mv);
}

uint16_t PWM_DAC_GetVoltage01Mv(uint8_t ch)
{
    if (ch < PWM_DAC_CH_COUNT)
    {
        return s_ch[ch].target_01mv;
    }
    return 0U;
}

uint16_t PWM_DAC_GetVoltageMv(uint8_t ch)
{
    return (uint16_t)((PWM_DAC_GetVoltage01Mv(ch) + 5U) / 10U);
}

uint16_t PWM_DAC_GetDutyBp(uint8_t ch)
{
    if (ch >= PWM_DAC_CH_COUNT)
    {
        return 0U;
    }
    uint32_t total_sub = (uint32_t)s_ch[ch].base_ccr * PWM_DAC_DITHER_SCALE + s_ch[ch].frac;
    uint32_t scale_total = (uint32_t)PWM_DAC_PERIOD * PWM_DAC_DITHER_SCALE;
    return (uint16_t)((total_sub * 10000U + scale_total / 2U) / scale_total);
}

void PWM_DAC_Init(void)
{
    DMA_HandleTypeDef *hdma_cc3 = htim1.hdma[TIM_DMA_ID_CC3];

    /* 停止 TIM1 再对齐配置，避免半截周期触发 DMA 造成 CCR1/CCR2 错位 */
    __HAL_TIM_DISABLE(&htim1);
    __HAL_TIM_DISABLE_DMA(&htim1, TIM_DMA_CC3);
    TIM_CCxChannelCmd(htim1.Instance, TIM_CHANNEL_1, TIM_CCx_DISABLE);
    TIM_CCxChannelCmd(htim1.Instance, TIM_CHANNEL_2, TIM_CCx_DISABLE);

    /* 按硬件驱动级是否反相设置 CH1/CH2 输出极性：LOW 极性下 CCR 越大低电平越多 -> 推挽输出越高 */
#if (PWM_DAC_INVERT_OUTPUT != 0U)
    TIM1->CCER |= (TIM_CCER_CC1P | TIM_CCER_CC2P);
#else
    TIM1->CCER &= ~(TIM_CCER_CC1P | TIM_CCER_CC2P);
#endif

    /* 默认安全初值：DAC_CV = 2.500V（对应最低输出电压 ~39.27V），DAC_CC = 0.000V（最小限流） */
    PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CV, PWM_DAC_VREF_01MV);
    PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CC, 0U);

    __HAL_TIM_SET_PRESCALER(&htim1, 0U);
    __HAL_TIM_SET_AUTORELOAD(&htim1, PWM_DAC_ARR);
    __HAL_TIM_SET_COMPARE(&htim1, TIM_CHANNEL_3, PWM_DAC_CH3_TRIGGER_CCR);
    TIM1->CCR1 = s_dma_buf[0][PWM_DAC_CH_CV];
    TIM1->CCR2 = s_dma_buf[0][PWM_DAC_CH_CC];
    HAL_TIM_GenerateEvent(&htim1, TIM_EVENTSOURCE_UPDATE);

    /* 禁用 DMA1_Channel6 中断，保持 0% CPU 开销纯硬件循环 */
    HAL_NVIC_DisableIRQ(DMA1_Channel6_IRQn);
    if (hdma_cc3 == NULL || HAL_DMA_Start(hdma_cc3,
                                          (uint32_t)s_dma_buf,
                                          (uint32_t)&TIM1->DMAR,
                                          PWM_DAC_DITHER_SCALE * PWM_DAC_CH_COUNT) != HAL_OK)
    {
        Error_Handler();
    }

    /* 配置 TIM1_CH3 在每周期中点触发 DMA Burst，连续搬运 2 个寄存器 (CCR1, CCR2) */
    TIM1->DCR = (TIM_DMABASE_CCR1 | TIM_DMABURSTLENGTH_2TRANSFERS);
    __HAL_TIM_CLEAR_FLAG(&htim1, TIM_FLAG_UPDATE | TIM_FLAG_CC3);
    __HAL_TIM_ENABLE_DMA(&htim1, TIM_DMA_CC3);

    HAL_TIM_PWM_Start(&htim1, TIM_CHANNEL_1);
    HAL_TIM_PWM_Start(&htim1, TIM_CHANNEL_2);
}
