#include "adc_monitor.h"
#include "adc.h"
#include "power_ctrl.h"

#define ADC_POLL_PERIOD_MS      10U
#define ADC_FULL_SCALE          4095U
#define ADC_VREFINT_TYP_MV      1200U   /* STM32F103 内部参考电压典型值 (mV) */
#define NTC_PULLUP_OHM          2000U   /* R1 / R2 = 2.0 kΩ */
#define NTC_RAW_MIN_VALID       20U     /* 低于此值判定 NTC 短路 */
#define NTC_RAW_MAX_VALID       4075U   /* 高于此值判定 NTC 开路 */

/* MF52B103F3950L060 (10kΩ±1% @ 25°C, B25/50=3950K±1%, B25/85≈3989K) 原厂 R-T 表
 * 温度范围 -20°C ~ 125°C, 步进 5°C, 单位: Ω
 */
#define NTC_TABLE_MIN_C         (-20)
#define NTC_TABLE_STEP_C        5
#define NTC_TABLE_SIZE          30U

static const uint32_t s_ntc_ohm_table[NTC_TABLE_SIZE] = {
     99102U, /* -20°C */
     74183U, /* -15°C */
     56071U, /* -10°C */
     42774U, /*  -5°C */
     32919U, /*   0°C */
     25547U, /*   5°C */
     19987U, /*  10°C */
     15752U, /*  15°C */
     12507U, /*  20°C */
     10000U, /*  25°C */
      8048U, /*  30°C */
      6518U, /*  35°C */
      5311U, /*  40°C */
      4353U, /*  45°C */
      3588U, /*  50°C */
      2973U, /*  55°C */
      2476U, /*  60°C */
      2072U, /*  65°C */
      1742U, /*  70°C */
      1471U, /*  75°C */
      1248U, /*  80°C */
      1063U, /*  85°C */
       909U, /*  90°C */
       781U, /*  95°C */
       673U, /* 100°C */
       582U, /* 105°C */
       505U, /* 110°C */
       440U, /* 115°C */
       384U, /* 120°C */
       337U  /* 125°C */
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

/**
 * @brief  按当前 VDDA 基准将 12-bit ADC 原始值换算为引脚电压（四舍五入，单位 mV）
 */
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

/**
 * @brief  将滤波后的 6 路 ADC 原始值统一换算为电压/电流/DAC回采/温度等物理量
 */
static void update_physical_values(void)
{
    /* 1. 输出电压 VOUT：优先使用多点分段校准表直接由 ADC raw 插值还原（消除分压电阻与 VREFINT 偏差） */
    uint32_t cal_vout_mv = 0U;
    if (Power_VoutCal_AdcRawToMv(s_meas.raw[ADC_CH_VOUT], &cal_vout_mv) != 0U)
    {
        s_meas.vout_mv = cal_vout_mv;
    }
    else
    {
        uint32_t v_den = (uint32_t)ADC_FULL_SCALE * ADC_VOUT_DIV_DEN;
        uint32_t v_num = (uint32_t)s_meas.raw[ADC_CH_VOUT] * s_vdda_mv * ADC_VOUT_DIV_NUM;
        s_meas.vout_mv = (v_num + (v_den / 2U)) / v_den;
    }

    /* 2. 双路 DAC 缓冲输出回采电压 */
    s_meas.dac_cv_mv = adc_raw_to_mv(s_meas.raw[ADC_CH_DAC_CV]);
    s_meas.dac_cc_mv = adc_raw_to_mv(s_meas.raw[ADC_CH_DAC_CC]);

    /* 3. 输出电流 IOUT：扣除空载零偏后一步 64 位定点四舍五入换算，消除中间 mV 截断误差 */
    uint16_t raw_i = s_meas.raw[ADC_CH_IOUT];
    if (raw_i > s_meas.isense_zero_raw)
    {
        uint64_t i_num = (uint64_t)(raw_i - s_meas.isense_zero_raw) * (uint64_t)s_vdda_mv * 1000ULL;
        uint64_t i_den = (uint64_t)ADC_FULL_SCALE * (uint64_t)s_isense_mv_per_a;
        s_meas.iout_ma = (uint32_t)((i_num + (i_den / 2ULL)) / i_den);
    }
    else
    {
        s_meas.iout_ma = 0U;
    }

    /* 4. 双路 NTC 温度查表插值（TEMP_A / TEMP_B 均为 10k B3950 探头） */
    s_meas.temp_a_01c = ntc_raw_to_01c(s_meas.raw[ADC_CH_TEMP_A]);
    s_meas.temp_b_01c = ntc_raw_to_01c(s_meas.raw[ADC_CH_TEMP_B]);
}

/* 上电通过内部 1.20V 基准 (ADC1_IN17) 反推实际 VDDA (mV)：
 * 重初始化后校准 -> 等待稳定 -> 丢弃前 4 次 -> 采 32 次排序去最大/最小各 4 个求均值
 */
static void adc_auto_measure_vdda(void)
{
    enum
    {
        VREFINT_DISCARD_CNT = 4U,
        VREFINT_SAMPLE_CNT  = 32U,
        VREFINT_TRIM_CNT    = 4U
    };

    ADC_ChannelConfTypeDef sConfig = {0};

    hadc1.Init.ScanConvMode = ADC_SCAN_DISABLE;
    hadc1.Init.ContinuousConvMode = DISABLE;
    hadc1.Init.NbrOfConversion = 1U;
    if (HAL_ADC_Init(&hadc1) != HAL_OK)
    {
        return;
    }

    /* 重初始化后立即执行 ADC 内部校准，确保本次基准采样校准寄存器有效 */
    (void)HAL_ADCEx_Calibration_Start(&hadc1);

    /* F103 手册要求 VREFINT 采样时间 >= 17.1us；12MHz 下 239.5 周期 ≈ 21us */
    sConfig.Channel = ADC_CHANNEL_VREFINT;
    sConfig.Rank = ADC_REGULAR_RANK_1;
    sConfig.SamplingTime = ADC_SAMPLETIME_239CYCLES_5;
    if (HAL_ADC_ConfigChannel(&hadc1, &sConfig) != HAL_OK)
    {
        MX_ADC1_Init();
        return;
    }

    /* 等待内部 VREFINT 使能稳定 (手册最大 10us) */
    HAL_Delay(1);

    /* 1. 丢弃前 4 次热身采样，排空片内采样电容残留电荷（保持 ADON 常开避免反复上下电扰动） */
    for (uint8_t i = 0U; i < VREFINT_DISCARD_CNT; i++)
    {
        if (HAL_ADC_Start(&hadc1) == HAL_OK)
        {
            (void)HAL_ADC_PollForConversion(&hadc1, 10U);
            (void)HAL_ADC_GetValue(&hadc1);
        }
    }

    /* 2. 连续采集 32 次有效样本 */
    uint16_t samples[VREFINT_SAMPLE_CNT];
    uint8_t valid_cnt = 0U;
    for (uint8_t i = 0U; i < VREFINT_SAMPLE_CNT; i++)
    {
        if (HAL_ADC_Start(&hadc1) == HAL_OK)
        {
            if (HAL_ADC_PollForConversion(&hadc1, 10U) == HAL_OK)
            {
                samples[valid_cnt++] = (uint16_t)HAL_ADC_GetValue(&hadc1);
            }
        }
    }
    (void)HAL_ADC_Stop(&hadc1);

    /* 3. 插入排序后去掉最小 4 个和最大 4 个，直接用累加和反推 VDDA 保留过采样小数分辨率 */
    if (valid_cnt > (2U * VREFINT_TRIM_CNT))
    {
        for (uint8_t i = 1U; i < valid_cnt; i++)
        {
            uint16_t key = samples[i];
            int8_t j = (int8_t)i - 1;
            while (j >= 0 && samples[j] > key)
            {
                samples[j + 1] = samples[j];
                j--;
            }
            samples[j + 1] = key;
        }

        uint32_t sum = 0U;
        uint8_t keep_cnt = (uint8_t)(valid_cnt - (2U * VREFINT_TRIM_CNT));
        for (uint8_t i = VREFINT_TRIM_CNT; i < (valid_cnt - VREFINT_TRIM_CNT); i++)
        {
            sum += samples[i];
        }

        if (sum > 0U)
        {
            /* 1200 * 4095 * 24 = 117,936,000，远小于 uint32_t 上限，分辨率细化至 ~0.1 mV */
            uint32_t num = (uint32_t)ADC_VREFINT_TYP_MV * ADC_FULL_SCALE * keep_cnt;
            uint32_t vdda = (num + (sum / 2U)) / sum;
            if (vdda >= 3000U && vdda <= 3600U)
            {
                s_vdda_mv = (uint16_t)vdda;
            }
        }
    }

    /* 恢复 CubeMX 原有的 6 路连续扫描 DMA 配置 */
    MX_ADC1_Init();
}

/**
 * @brief  初始化 ADC 监测模块：自校准 -> VREFINT 反推 VDDA -> 恢复 6 路再校准 -> 启动 DMA1_Ch1 循环采样
 */
void ADC_Monitor_Init(void)
{
    /* F1 系列 ADC 上电后先执行内部校准以提高精度 */
    (void)HAL_ADCEx_Calibration_Start(&hadc1);

    /* 开机自动通过内部 1.2V VREFINT 反推实际 VDDA */
    adc_auto_measure_vdda();

    /* 恢复 6 路配置后再执行一次校准并启动纯硬件 DMA 循环采样 */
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

/**
 * @brief  ADC 监测周期调度任务（主循环非阻塞调用，10 ms 节拍）
 * @note   对 DMA 原始数组执行 Q4 定点一阶 IIR 低通滤波，并刷新所有物理量
 */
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

/**
 * @brief  空载电流校零：连续采样 16 次 IOUT 通道取均值作为零点偏置
 * @note   仅在确认空载 (0 A) 时由上位机指令触发，内部含 16 ms 短延时
 */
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

/**
 * @brief  获取最新 ADC 监测数据结构只读指针
 */
const AdcMeasure_t *ADC_Monitor_GetData(void)
{
    return &s_meas;
}

/**
 * @brief  获取两路 NTC 中的较高温度（单位 0.1°C）
 * @return 有效温度值；若单路异常返回另一路；两路均异常返回 ADC_TEMP_INVALID
 */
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

/**
 * @brief  获取当前生效的 ADC 模拟供电基准 VDDA（单位 mV）
 */
uint16_t ADC_Monitor_GetVddaMv(void)
{
    return s_vdda_mv;
}

/**
 * @brief  手动设置 VDDA 基准电压（合法范围 3000 ~ 3600 mV）并立即刷新物理量
 * @return 1: 设置成功; 0: 参数越界
 */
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

/**
 * @brief  获取当前电流采样灵敏度（单位 mV/A，默认 100 = 5mΩ × 20V/V）
 */
uint16_t ADC_Monitor_GetIsenseMvPerA(void)
{
    return s_isense_mv_per_a;
}

/**
 * @brief  设置电流采样灵敏度（合法范围 20 ~ 500 mV/A）并立即刷新电流读数
 * @return 1: 设置成功; 0: 参数越界
 */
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
