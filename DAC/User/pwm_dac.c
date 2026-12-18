#include "pwm_dac.h"
#include "tim.h"

typedef struct
{
    uint16_t target_01mv;
    uint16_t base_ccr;
    uint8_t  frac;
} PwmDacChannel_t;

typedef struct
{
    uint16_t gain_x10000;
    int16_t  offset_01mv;
} PwmDacCalib_t;

/* PWM DAC 状态与独立 DMA 循环表: [通道 0=CV/1=CC][周期索引 0..9] */
static PwmDacChannel_t   s_ch[PWM_DAC_CH_COUNT] = {0};
static PwmDacCalib_t     s_cal[PWM_DAC_CH_COUNT] = {
    { PWM_DAC_CV_GAIN_DEFAULT, PWM_DAC_CV_OFFSET_DEFAULT },
    { PWM_DAC_CC_GAIN_DEFAULT, PWM_DAC_CC_OFFSET_DEFAULT }
};
static volatile uint16_t s_dma_buf[PWM_DAC_CH_COUNT][PWM_DAC_DITHER_SCALE] = {0};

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
        s_dma_buf[ch][i] = ccr;
    }
}

/* 将已限幅的最终硬件电压 (0.1mV) 换算为 CCR 抖动表并刷新 DMA */
static void pwm_dac_apply_output(uint8_t ch, uint16_t target_01mv, uint16_t v_out_01mv)
{
    /* 将输出电压折算为 0.1 计数子步进，拆分为整数基础 CCR 与 0~9 抖动小数部分 */
    uint32_t total_sub = ((uint32_t)v_out_01mv * PWM_DAC_PERIOD * PWM_DAC_DITHER_SCALE
                          + PWM_DAC_VREF_01MV / 2U) / PWM_DAC_VREF_01MV;
    uint16_t base = (uint16_t)(total_sub / PWM_DAC_DITHER_SCALE);
    uint8_t  frac = (uint8_t)(total_sub % PWM_DAC_DITHER_SCALE);

    if (base >= PWM_DAC_PERIOD)
    {
        base = PWM_DAC_PERIOD;
        frac = 0U;
    }

    uint16_t prev_base = s_ch[ch].base_ccr;
    s_ch[ch].target_01mv = target_01mv;
    s_ch[ch].base_ccr = base;
    s_ch[ch].frac = frac;

    update_dma_pattern(ch, base, frac);

    /* 满量程 CCR == 2500 (> ARR 2499) 时比较事件不会触发；
     * 进出 100% 占空比时直接写一次预装载 CCRx，下一 UEV 立即生效并无缝恢复 DMA 触发
     */
    if (prev_base >= PWM_DAC_PERIOD || base >= PWM_DAC_PERIOD)
    {
        if (ch == PWM_DAC_CH_CV)
        {
            TIM1->CCR1 = s_dma_buf[PWM_DAC_CH_CV][0];
        }
        else
        {
            TIM1->CCR2 = s_dma_buf[PWM_DAC_CH_CC][0];
        }
    }
}

/**
 * @brief  设置指定通道 DAC 目标电压（单位 0.1 mV），自动叠加线性校准并刷新 10 周期抖动表
 * @param  ch     通道号 (PWM_DAC_CH_CV / PWM_DAC_CH_CC)
 * @param  v_01mv 目标电压，单位 0.1 mV (0 ~ 25000 对应 0.0000 ~ 2.5000 V)
 */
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

    /* 线性校准补偿: V_cmd = V_target * gain_x10000 / 10000 + offset_01mv */
    int32_t v_comp = ((int32_t)v_01mv * (int32_t)s_cal[ch].gain_x10000 + 5000) / 10000
                     + (int32_t)s_cal[ch].offset_01mv;
    if (v_comp < 0)
    {
        v_comp = 0;
    }
    if (v_comp > (int32_t)PWM_DAC_VREF_01MV)
    {
        v_comp = (int32_t)PWM_DAC_VREF_01MV;
    }

    pwm_dac_apply_output(ch, v_01mv, (uint16_t)v_comp);
}

/**
 * @brief  直接设置指定通道原始 DAC 电压（绕过 gain/offset 线性补偿，供多点分段校准表使用）
 * @param  ch     通道号 (PWM_DAC_CH_CV / PWM_DAC_CH_CC)
 * @param  v_01mv 原始电压，单位 0.1 mV (0 ~ 25000)
 */
void PWM_DAC_SetRawVoltage01Mv(uint8_t ch, uint16_t v_01mv)
{
    if (ch >= PWM_DAC_CH_COUNT)
    {
        return;
    }

    if (v_01mv > PWM_DAC_VREF_01MV)
    {
        v_01mv = PWM_DAC_VREF_01MV;
    }

    pwm_dac_apply_output(ch, v_01mv, v_01mv);
}

/**
 * @brief  设置指定通道 DAC 目标电压（单位 mV，范围 0 ~ 2500 mV）
 */
void PWM_DAC_SetVoltageMv(uint8_t ch, uint16_t mv)
{
    if (mv > PWM_DAC_VREF_MV)
    {
        mv = PWM_DAC_VREF_MV;
    }
    PWM_DAC_SetVoltage01Mv(ch, (uint16_t)(mv * 10U));
}

/**
 * @brief  按千分比占空比设置指定通道 DAC 输出
 * @param  ch       通道号
 * @param  permille 占空比千分比 (0 ~ 1000 对应 0.0% ~ 100.0%)
 */
void PWM_DAC_SetDutyPermille(uint8_t ch, uint16_t permille)
{
    if (permille > 1000U)
    {
        permille = 1000U;
    }
    uint16_t v_01mv = (uint16_t)(((uint32_t)permille * PWM_DAC_VREF_01MV + 500U) / 1000U);
    PWM_DAC_SetVoltage01Mv(ch, v_01mv);
}

/**
 * @brief  获取指定通道当前设定的目标电压（单位 0.1 mV）
 */
uint16_t PWM_DAC_GetVoltage01Mv(uint8_t ch)
{
    if (ch < PWM_DAC_CH_COUNT)
    {
        return s_ch[ch].target_01mv;
    }
    return 0U;
}

/**
 * @brief  获取指定通道当前设定的目标电压（四舍五入，单位 mV）
 */
uint16_t PWM_DAC_GetVoltageMv(uint8_t ch)
{
    return (uint16_t)((PWM_DAC_GetVoltage01Mv(ch) + 5U) / 10U);
}

/**
 * @brief  获取指定通道当前实际占空比（单位万分比，0 ~ 10000 对应 0.00% ~ 100.00%）
 */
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

/**
 * @brief  设置通道线性校准增益（x10000，合法范围 8500 ~ 11500）并立即刷新输出
 * @return 1: 设置成功; 0: 参数越界
 */
uint8_t PWM_DAC_SetGainX10000(uint8_t ch, uint16_t gain_x10000)
{
    if (ch >= PWM_DAC_CH_COUNT || gain_x10000 < PWM_DAC_GAIN_MIN || gain_x10000 > PWM_DAC_GAIN_MAX)
    {
        return 0U;
    }
    s_cal[ch].gain_x10000 = gain_x10000;
    PWM_DAC_SetVoltage01Mv(ch, s_ch[ch].target_01mv);
    return 1U;
}

/**
 * @brief  读取通道线性校准增益（x10000，非法通道返回 10000）
 */
uint16_t PWM_DAC_GetGainX10000(uint8_t ch)
{
    if (ch < PWM_DAC_CH_COUNT)
    {
        return s_cal[ch].gain_x10000;
    }
    return 10000U;
}

/**
 * @brief  设置通道线性校准零偏（单位 0.1 mV，合法范围 -2000 ~ +2000）并立即刷新输出
 * @return 1: 设置成功; 0: 参数越界
 */
uint8_t PWM_DAC_SetOffset01Mv(uint8_t ch, int16_t offset_01mv)
{
    if (ch >= PWM_DAC_CH_COUNT || offset_01mv < PWM_DAC_OFFSET_MIN || offset_01mv > PWM_DAC_OFFSET_MAX)
    {
        return 0U;
    }
    s_cal[ch].offset_01mv = offset_01mv;
    PWM_DAC_SetVoltage01Mv(ch, s_ch[ch].target_01mv);
    return 1U;
}

/**
 * @brief  读取通道线性校准零偏（单位 0.1 mV，非法通道返回 0）
 */
int16_t PWM_DAC_GetOffset01Mv(uint8_t ch)
{
    if (ch < PWM_DAC_CH_COUNT)
    {
        return s_cal[ch].offset_01mv;
    }
    return 0;
}

/**
 * @brief  将 CV/CC 两路校准系数恢复为出厂默认宏并立即重算输出
 */
void PWM_DAC_ResetCalib(void)
{
    s_cal[PWM_DAC_CH_CV].gain_x10000 = PWM_DAC_CV_GAIN_DEFAULT;
    s_cal[PWM_DAC_CH_CV].offset_01mv = PWM_DAC_CV_OFFSET_DEFAULT;
    s_cal[PWM_DAC_CH_CC].gain_x10000 = PWM_DAC_CC_GAIN_DEFAULT;
    s_cal[PWM_DAC_CH_CC].offset_01mv = PWM_DAC_CC_OFFSET_DEFAULT;

    for (uint8_t ch = 0U; ch < PWM_DAC_CH_COUNT; ch++)
    {
        PWM_DAC_SetVoltage01Mv(ch, s_ch[ch].target_01mv);
    }
}

/**
 * @brief  初始化双路 PWM-DAC（TIM1 28.8 kHz + DMA1_Ch2/Ch3 10 周期抖动循环搬运，0% CPU）
 */
void PWM_DAC_Init(void)
{
    DMA_HandleTypeDef *hdma_cc1 = htim1.hdma[TIM_DMA_ID_CC1];
    DMA_HandleTypeDef *hdma_cc2 = htim1.hdma[TIM_DMA_ID_CC2];

    /* 停止 TIM1 再对齐配置，避免半截周期触发 DMA */
    __HAL_TIM_DISABLE(&htim1);
    __HAL_TIM_DISABLE_DMA(&htim1, TIM_DMA_CC1 | TIM_DMA_CC2 | TIM_DMA_CC3);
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
    TIM1->CCR1 = s_dma_buf[PWM_DAC_CH_CV][0];
    TIM1->CCR2 = s_dma_buf[PWM_DAC_CH_CC][0];
    HAL_TIM_GenerateEvent(&htim1, TIM_EVENTSOURCE_UPDATE);

    /* 禁用 DMA1_Ch2/Ch3 中断，保持 0% CPU 开销纯硬件循环搬运 */
    HAL_NVIC_DisableIRQ(DMA1_Channel2_IRQn);
    HAL_NVIC_DisableIRQ(DMA1_Channel3_IRQn);
    if (hdma_cc1 == NULL || HAL_DMA_Start(hdma_cc1,
                                          (uint32_t)s_dma_buf[PWM_DAC_CH_CV],
                                          (uint32_t)&TIM1->CCR1,
                                          PWM_DAC_DITHER_SCALE) != HAL_OK)
    {
        Error_Handler();
    }
    if (hdma_cc2 == NULL || HAL_DMA_Start(hdma_cc2,
                                          (uint32_t)s_dma_buf[PWM_DAC_CH_CC],
                                          (uint32_t)&TIM1->CCR2,
                                          PWM_DAC_DITHER_SCALE) != HAL_OK)
    {
        Error_Handler();
    }

    __HAL_TIM_CLEAR_FLAG(&htim1, TIM_FLAG_UPDATE | TIM_FLAG_CC1 | TIM_FLAG_CC2);
    __HAL_TIM_ENABLE_DMA(&htim1, TIM_DMA_CC1);
    __HAL_TIM_ENABLE_DMA(&htim1, TIM_DMA_CC2);

    HAL_TIM_PWM_Start(&htim1, TIM_CHANNEL_1);
    HAL_TIM_PWM_Start(&htim1, TIM_CHANNEL_2);
}
