#include "adc_monitor.h"
#include "adc.h"

#define ADC_POLL_PERIOD_MS      10U
#define ADC_FULL_SCALE          4095U
#define NTC_PULLUP_OHM          2000U   /* R1 / R2 = 2.0 kΩ */
#define NTC_RAW_MIN_VALID       20U     /* 低于此值判定 NTC 短路 */
#define NTC_RAW_MAX_VALID       4075U   /* 高于此值判定 NTC 开路 */

/* 4.7kΩ @ 25°C, B25/50 = 3950K 标准 NTC 阻值表 (-20°C ~ 125°C, 步进 5°C, 单位: Ω)
 * R(T) = 4700 * exp(3950 * (1/(T+273.15) - 1/298.15))
 */
#define NTC_TABLE_MIN_C         (-20)
#define NTC_TABLE_STEP_C        5
#define NTC_TABLE_SIZE          30U

static const uint32_t s_ntc_ohm_table[NTC_TABLE_SIZE] = {
    45598U, /* -20°C */
    34242U, /* -15°C */
    25967U, /* -10°C */
    19874U, /*  -5°C */
    15346U, /*   0°C */
    11950U, /*   5°C */
     9381U, /*  10°C */
     7420U, /*  15°C */
     5911U, /*  20°C */
     4700U, /*  25°C (精确标称值) */
     3788U, /*  30°C */
     3072U, /*  35°C */
     2506U, /*  40°C */
     2056U, /*  45°C */
     1696U, /*  50°C */
     1406U, /*  55°C */
     1172U, /*  60°C */
      982U, /*  65°C */
      826U, /*  70°C */
      698U, /*  75°C */
      592U, /*  80°C */
      504U, /*  85°C */
      431U, /*  90°C */
      370U, /*  95°C */
      319U, /* 100°C */
      276U, /* 105°C */
      240U, /* 110°C */
      209U, /* 115°C */
      183U, /* 120°C */
      160U  /* 125°C */
};

/* DMA 循环写入的原始采样缓冲区 */
static volatile uint16_t s_dma_raw[ADC_CH_COUNT] = {0};

/* Q4 定点 IIR 滤波累加器（alpha = 1/8） */
static uint32_t     s_filt_q4[ADC_CH_COUNT] = {0};
static uint8_t      s_filt_inited = 0U;
static uint32_t     s_last_tick = 0U;
static uint16_t     s_vdda_mv = ADC_VDDA_MV;
static uint16_t     s_isense_mv_per_a = ADC_ISENSE_MV_PER_A;
static AdcMeasure_t s_meas = {0};

static uint16_t adc_raw_to_mv(uint16_t raw)
{
    return (uint16_t)(((uint32_t)raw * s_vdda_mv + (ADC_FULL_SCALE / 2U)) / ADC_FULL_SCALE);
}

/* 由 ADC 原始值查表线性插值换算 NTC 温度 (0.1°C) */
static int16_t ntc_raw_to_01c(uint16_t raw)
{
    if (raw < NTC_RAW_MIN_VALID || raw > NTC_RAW_MAX_VALID)
    {
        return ADC_TEMP_INVALID;
    }

    uint32_t r_ohm = ((uint32_t)NTC_PULLUP_OHM * raw) / (ADC_FULL_SCALE - raw);

    if (r_ohm >= s_ntc_ohm_table[0])
    {
        return (int16_t)(NTC_TABLE_MIN_C * 10);
    }
    if (r_ohm <= s_ntc_ohm_table[NTC_TABLE_SIZE - 1U])
    {
        return (int16_t)((NTC_TABLE_MIN_C + (int32_t)(NTC_TABLE_SIZE - 1U) * NTC_TABLE_STEP_C) * 10);
    }

    for (uint8_t i = 0U; i < (NTC_TABLE_SIZE - 1U); i++)
    {
        uint32_t r_hi = s_ntc_ohm_table[i];
        uint32_t r_lo = s_ntc_ohm_table[i + 1U];
        if (r_ohm <= r_hi && r_ohm >= r_lo)
        {
            int32_t t_base_01c = (NTC_TABLE_MIN_C + (int32_t)i * NTC_TABLE_STEP_C) * 10;
            uint32_t span = r_hi - r_lo;
            uint32_t frac = (span > 0U) ? (((r_hi - r_ohm) * (uint32_t)(NTC_TABLE_STEP_C * 10) + span / 2U) / span) : 0U;
            return (int16_t)(t_base_01c + (int32_t)frac);
        }
    }

    return ADC_TEMP_INVALID;
}

static void update_physical_values(void)
{
    uint16_t v_pin_mv = adc_raw_to_mv(s_meas.raw[ADC_CH_VOUT]);
    s_meas.vout_mv = ((uint32_t)v_pin_mv * ADC_VOUT_DIV_NUM) / ADC_VOUT_DIV_DEN;

    s_meas.dac_cv_mv = adc_raw_to_mv(s_meas.raw[ADC_CH_DAC_CV]);
    s_meas.dac_cc_mv = adc_raw_to_mv(s_meas.raw[ADC_CH_DAC_CC]);

    uint16_t raw_i = s_meas.raw[ADC_CH_IOUT];
    if (raw_i > s_meas.isense_zero_raw)
    {
        uint16_t diff_mv = adc_raw_to_mv((uint16_t)(raw_i - s_meas.isense_zero_raw));
        s_meas.iout_ma = ((uint32_t)diff_mv * 1000U) / s_isense_mv_per_a;
    }
    else
    {
        s_meas.iout_ma = 0U;
    }

    s_meas.temp_a_01c = ntc_raw_to_01c(s_meas.raw[ADC_CH_TEMP_A]);
    s_meas.temp_b_01c = ntc_raw_to_01c(s_meas.raw[ADC_CH_TEMP_B]);
}

void ADC_Monitor_Init(void)
{
    /* F1 系列 ADC 上电后先执行内部校准以提高精度 */
    (void)HAL_ADCEx_Calibration_Start(&hadc1);

    /* 禁用 DMA1_Channel1 中断，后台纯硬件循环搬运 6 路采样，0% CPU 开销 */
    HAL_NVIC_DisableIRQ(DMA1_Channel1_IRQn);
    if (HAL_ADC_Start_DMA(&hadc1, (uint32_t *)s_dma_raw, ADC_CH_COUNT) != HAL_OK)
    {
        Error_Handler();
    }

    s_filt_inited = 0U;
    s_meas.isense_zero_raw = 0U;
    s_last_tick = HAL_GetTick();
}

void ADC_Monitor_Process(void)
{
    uint32_t now = HAL_GetTick();
    if (s_filt_inited != 0U && (now - s_last_tick) < ADC_POLL_PERIOD_MS)
    {
        return;
    }
    s_last_tick = now;

    for (uint8_t i = 0U; i < ADC_CH_COUNT; i++)
    {
        uint16_t sample = s_dma_raw[i];
        if (s_filt_inited == 0U)
        {
            s_filt_q4[i] = (uint32_t)sample << 4U;
        }
        else
        {
            /* 一阶 IIR 低通滤波: y[n] = y[n-1] + (x[n] - y[n-1]) / 8 */
            int32_t delta = ((int32_t)sample << 4U) - (int32_t)s_filt_q4[i];
            s_filt_q4[i] = (uint32_t)((int32_t)s_filt_q4[i] + (delta / 8));
        }
        s_meas.raw[i] = (uint16_t)((s_filt_q4[i] + 8U) >> 4U);
    }

    s_filt_inited = 1U;
    update_physical_values();
}

void ADC_Monitor_CalibrateCurrentZero(void)
{
    uint32_t sum = 0U;
    for (uint8_t i = 0U; i < 16U; i++)
    {
        sum += s_dma_raw[ADC_CH_IOUT];
        HAL_Delay(1);
    }
    s_meas.isense_zero_raw = (uint16_t)((sum + 8U) / 16U);
    update_physical_values();
}

const AdcMeasure_t *ADC_Monitor_GetData(void)
{
    return &s_meas;
}

int16_t ADC_Monitor_GetMaxTemp01C(void)
{
    int16_t ta = s_meas.temp_a_01c;
    int16_t tb = s_meas.temp_b_01c;

    if (ta == ADC_TEMP_INVALID && tb == ADC_TEMP_INVALID)
    {
        return ADC_TEMP_INVALID;
    }
    if (ta == ADC_TEMP_INVALID)
    {
        return tb;
    }
    if (tb == ADC_TEMP_INVALID)
    {
        return ta;
    }
    return (ta >= tb) ? ta : tb;
}

uint16_t ADC_Monitor_GetVddaMv(void)
{
    return s_vdda_mv;
}

uint8_t ADC_Monitor_SetVddaMv(uint16_t vdda_mv)
{
    if (vdda_mv < 3000U || vdda_mv > 3600U)
    {
        return 0U;
    }
    s_vdda_mv = vdda_mv;
    update_physical_values();
    return 1U;
}

uint16_t ADC_Monitor_GetIsenseMvPerA(void)
{
    return s_isense_mv_per_a;
}

uint8_t ADC_Monitor_SetIsenseMvPerA(uint16_t mv_per_a)
{
    if (mv_per_a < 20U || mv_per_a > 500U)
    {
        return 0U;
    }
    s_isense_mv_per_a = mv_per_a;
    update_physical_values();
    return 1U;
}
