#include "power_ctrl.h"
#include "adc_monitor.h"
#include "pwm_dac.h"
#include <string.h>

static PowerState_t s_state = POWER_STATE_STANDBY;
static uint8_t      s_fault_flags = POWER_FAULT_NONE;
static uint32_t     s_state_tick = 0U;

static uint32_t     s_ovp_start_tick = 0U;
static uint32_t     s_ocp_start_tick = 0U;
static uint32_t     s_otp_start_tick = 0U;

static uint32_t     s_ovp_limit_mv = POWER_OVP_LIMIT_MV;
static uint32_t     s_ocp_limit_ma = POWER_OCP_LIMIT_MA;
static int16_t      s_otp_limit_01c = POWER_OTP_LIMIT_01C;
static uint32_t     s_target_vout_mv = POWER_VOUT_MIN_MV;
static uint32_t     s_target_iout_ma = 0U;

/* 输出电压多点分段校准表：生效表 + 上位机逐点写入暂存表 */
static PowerVoutCalPoint_t s_vout_cal_active[POWER_VOUT_CAL_MAX_POINTS];
static uint8_t             s_vout_cal_active_cnt = 0U;
static PowerVoutCalPoint_t s_vout_cal_staging[POWER_VOUT_CAL_MAX_POINTS];
static uint8_t             s_vout_cal_staging_cnt = 0U;
static uint16_t            s_vout_cal_staging_mask = 0U;
static uint8_t             s_vout_cal_staging_dirty = 0U;

/* 硬件极性：PB11 (MCU_BLK) = SET -> Q20导通 -> 光耦U28导通 -> 拉低原边BLK -> 关断LLC */
static void hw_llc_disable(void)
{
    HAL_GPIO_WritePin(MCU_BLK_GPIO_Port, MCU_BLK_Pin, GPIO_PIN_SET);
}

/**
 * @brief  拉低 PB11 (MCU_BLK) 释放原边 BLK，允许 LLC 主功率级工作
 */
static void hw_llc_enable(void)
{
    HAL_GPIO_WritePin(MCU_BLK_GPIO_Port, MCU_BLK_Pin, GPIO_PIN_RESET);
}

/**
 * @brief  立即硬件关断 LLC，置位对应故障标志并锁存至 FAULT 状态
 * @param  fault_bit 故障位掩码 (POWER_FAULT_OVP / OCP / OTP)
 */
static void trigger_fault(uint8_t fault_bit)
{
    hw_llc_disable();
    s_fault_flags |= fault_bit;
    s_state = POWER_STATE_FAULT;
}

/**
 * @brief  初始化电源控制状态机：默认硬件关断 LLC 并进入待机态
 */
void Power_Init(void)
{
    /* 上电首要动作：立即拉高 MCU_BLK 关断 LLC，防止复位期间 DAC_CV=0V 造成输出冲高到 62V */
    hw_llc_disable();

    s_state = POWER_STATE_STANDBY;
    s_fault_flags = POWER_FAULT_NONE;
    s_state_tick = HAL_GetTick();
    s_ovp_start_tick = 0U;
    s_ocp_start_tick = 0U;
    s_otp_start_tick = 0U;
    s_target_vout_mv = POWER_VOUT_MIN_MV;
    s_target_iout_ma = 0U;
}

/**
 * @brief  请求开启 LLC 输出（先进入 SOFT_START 等待 DAC 2 阶 RC 滤波稳定）
 * @return 1: 请求已接受; 0: 处于故障锁存态拒绝开机（需先清除故障）
 */
uint8_t Power_Enable(void)
{
    if (s_state == POWER_STATE_FAULT)
    {
        return 0U;
    }

    if (s_state == POWER_STATE_STANDBY)
    {
        s_state = POWER_STATE_SOFT_START;
        s_state_tick = HAL_GetTick();
    }
    return 1U;
}

/**
 * @brief  立即硬件关断 LLC 输出，非故障态下切回待机态
 */
void Power_Disable(void)
{
    hw_llc_disable();
    if (s_state != POWER_STATE_FAULT)
    {
        s_state = POWER_STATE_STANDBY;
    }
}

/**
 * @brief  清除所有故障锁存与去抖计时器，并保持关断回到待机态
 */
void Power_ClearFault(void)
{
    hw_llc_disable();
    s_fault_flags = POWER_FAULT_NONE;
    s_ovp_start_tick = 0U;
    s_ocp_start_tick = 0U;
    s_otp_start_tick = 0U;
    s_state = POWER_STATE_STANDBY;
}

/**
 * @brief  使用多点分段校准表将目标输出电压线性插值（含首尾外推）为原始 DAC_CV (0.1mV)
 */
static uint16_t vout_lut_interp_dac_01mv(uint32_t vout_mv)
{
    uint8_t n = s_vout_cal_active_cnt;
    uint8_t idx = 0U;

    if (vout_mv <= s_vout_cal_active[0].vout_mv)
    {
        idx = 0U;
    }
    else if (vout_mv >= s_vout_cal_active[n - 1U].vout_mv)
    {
        idx = (uint8_t)(n - 2U);
    }
    else
    {
        for (uint8_t i = 0U; i < (uint8_t)(n - 1U); i++)
        {
            if (vout_mv <= s_vout_cal_active[i + 1U].vout_mv)
            {
                idx = i;
                break;
            }
        }
    }

    int64_t v0 = (int64_t)s_vout_cal_active[idx].vout_mv;
    int64_t v1 = (int64_t)s_vout_cal_active[idx + 1U].vout_mv;
    int64_t d0 = (int64_t)s_vout_cal_active[idx].dac_01mv;
    int64_t d1 = (int64_t)s_vout_cal_active[idx + 1U].dac_01mv;

    int64_t dv_seg = v1 - v0;
    int64_t dd_seg = d1 - d0; /* 反相控制，恒为负数 */
    int64_t dv_req = (int64_t)vout_mv - v0;
    int64_t num = dv_req * dd_seg;
    int64_t delta = (num >= 0) ? ((num + (dv_seg / 2)) / dv_seg)
                               : ((num - (dv_seg / 2)) / dv_seg);

    int32_t dac = (int32_t)(d0 + delta);
    if (dac < 0)
    {
        dac = 0;
    }
    if (dac > (int32_t)PWM_DAC_VREF_01MV)
    {
        dac = (int32_t)PWM_DAC_VREF_01MV;
    }
    return (uint16_t)dac;
}

/**
 * @brief  按目标输出电压计算并更新 DAC_CV 设定值（优先使用多点分段校准表，未建表时回退理论公式）
 * @param  vout_mv 目标输出电压，单位 mV（限幅 39272 ~ 79603 mV）
 */
void Power_SetTargetVoutMv(uint32_t vout_mv)
{
    if (vout_mv > POWER_VOUT_MAX_MV)
    {
        vout_mv = POWER_VOUT_MAX_MV;
    }
    if (vout_mv < POWER_VOUT_MIN_MV)
    {
        vout_mv = POWER_VOUT_MIN_MV;
    }

    s_target_vout_mv = vout_mv;

    if (s_vout_cal_active_cnt >= 2U)
    {
        /* 端到端多点校准表已直接包含硬件全链路误差，绕过 PWM_DAC 线性补偿避免双重校准 */
        uint16_t dac_raw = vout_lut_interp_dac_01mv(vout_mv);
        PWM_DAC_SetRawVoltage01Mv(PWM_DAC_CH_CV, dac_raw);
        return;
    }

    /* 未启用多点校准表时，回退至标称理论公式 + PWM_DAC 线性补偿 */
    uint32_t diff_mv = (POWER_VOUT_NOM_MAX_MV > vout_mv) ? (POWER_VOUT_NOM_MAX_MV - vout_mv) : 0U;
    uint32_t dac_01mv = (uint32_t)(((uint64_t)diff_mv * 100000ULL + (POWER_VOUT_SLOPE_X10000 / 2U))
                        / POWER_VOUT_SLOPE_X10000);
    PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CV, (uint16_t)dac_01mv);
}

/**
 * @brief  按目标限流电流计算并更新 DAC_CC 设定值（扣除 IREF 硬件偏置 17.7 mV）
 * @param  iout_ma 目标限流值，单位 mA
 */
void Power_SetTargetIoutMa(uint32_t iout_ma)
{
    if (iout_ma > 50000U)
    {
        iout_ma = 50000U;
    }

    s_target_iout_ma = iout_ma;

    /* V_IREF(0.1mV) = iout_ma * isense_mv_per_a / 100，纯 32 位运算 */
    uint32_t iref_01mv = (iout_ma * ADC_Monitor_GetIsenseMvPerA() + 50U) / 100U;
    uint32_t dac_01mv = 0U;

    if (iref_01mv > 30000U)
    {
        iref_01mv = 30000U;
    }

    if (iref_01mv > POWER_IREF_OFFSET_01MV)
    {
        dac_01mv = ((iref_01mv - POWER_IREF_OFFSET_01MV) * 10000U
                    + (POWER_IREF_GAIN_X10000 / 2U))
                   / POWER_IREF_GAIN_X10000;
    }

    if (dac_01mv > PWM_DAC_VREF_01MV)
    {
        dac_01mv = PWM_DAC_VREF_01MV;
    }
    PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CC, (uint16_t)dac_01mv);
}

/**
 * @brief  获取当前目标输出电压设定值（单位 mV）
 */
uint32_t Power_GetTargetVoutMv(void)
{
    return s_target_vout_mv;
}

/**
 * @brief  获取当前目标限流电流设定值（单位 mA）
 */
uint32_t Power_GetTargetIoutMa(void)
{
    return s_target_iout_ma;
}

/**
 * @brief  软件 OVP/OCP/OTP 保护监测（连续超限满 100 ms 去抖后触发锁存关断）
 * @param  now 当前毫秒时间戳 (HAL_GetTick)
 */
static void check_protections(uint32_t now)
{
    const AdcMeasure_t *m = ADC_Monitor_GetData();
    int16_t max_t = ADC_Monitor_GetMaxTemp01C();

    /* 过压保护 (仅运行态检测) */
    if (s_state == POWER_STATE_RUNNING && m->vout_mv >= s_ovp_limit_mv)
    {
        if (s_ovp_start_tick == 0U)
        {
            s_ovp_start_tick = now;
        }
        else if ((now - s_ovp_start_tick) >= POWER_PROTECT_DEBOUNCE_MS)
        {
            trigger_fault(POWER_FAULT_OVP);
        }
    }
    else
    {
        s_ovp_start_tick = 0U;
    }

    /* 过流保护 (仅运行态检测) */
    if (s_state == POWER_STATE_RUNNING && m->iout_ma >= s_ocp_limit_ma)
    {
        if (s_ocp_start_tick == 0U)
        {
            s_ocp_start_tick = now;
        }
        else if ((now - s_ocp_start_tick) >= POWER_PROTECT_DEBOUNCE_MS)
        {
            trigger_fault(POWER_FAULT_OCP);
        }
    }
    else
    {
        s_ocp_start_tick = 0U;
    }

    /* 过温保护 (任意非故障态检测) */
    if (max_t != ADC_TEMP_INVALID && max_t >= s_otp_limit_01c)
    {
        if (s_otp_start_tick == 0U)
        {
            s_otp_start_tick = now;
        }
        else if ((now - s_otp_start_tick) >= POWER_PROTECT_DEBOUNCE_MS)
        {
            trigger_fault(POWER_FAULT_OTP);
        }
    }
    else
    {
        s_otp_start_tick = 0U;
    }
}

/**
 * @brief  电源控制与保护周期调度任务（主循环每次实时非阻塞调用）
 */
void Power_Process(void)
{
    uint32_t now = HAL_GetTick();

    /* 软启等待：确认 DAC 2 阶 RC 稳定后再释放 MCU_BLK 使能 LLC */
    if (s_state == POWER_STATE_SOFT_START)
    {
        if ((now - s_state_tick) >= POWER_DAC_SETTLE_MS)
        {
            hw_llc_enable();
            s_state = POWER_STATE_RUNNING;
        }
    }

    if (s_state != POWER_STATE_FAULT)
    {
        check_protections(now);
    }
}

/**
 * @brief  获取当前电源状态机状态 (STANDBY / SOFT_START / RUNNING / FAULT)
 */
PowerState_t Power_GetState(void)
{
    return s_state;
}

/**
 * @brief  获取当前故障标志位掩码 (OVP | OCP | OTP)
 */
uint8_t Power_GetFaultFlags(void)
{
    return s_fault_flags;
}

/**
 * @brief  判断当前是否处于恒流 (CC) 限流工作态
 * @return 1: 实测电流达到设定值 95% 且电压被拉低 > 0.5V; 0: 恒压 (CV) 或未运行
 */
uint8_t Power_IsCcMode(void)
{
    if (s_state != POWER_STATE_RUNNING)
    {
        return 0U;
    }

    /* 优先使用缓存的目标输出电压（多点校准生效时无需用固定公式反推）；DAC_CC 仍由当前设定换算 */
    uint32_t v_target_mv = s_target_vout_mv;
    if (s_vout_cal_active_cnt < 2U)
    {
        uint32_t dac_cv = PWM_DAC_GetVoltage01Mv(PWM_DAC_CH_CV);
        uint32_t v_drop = (uint32_t)(((uint64_t)dac_cv * POWER_VOUT_SLOPE_X10000 + 50000ULL) / 100000ULL);
        v_target_mv = (POWER_VOUT_NOM_MAX_MV > v_drop) ? (POWER_VOUT_NOM_MAX_MV - v_drop) : 0U;
        if (v_target_mv > POWER_VOUT_MAX_MV)
        {
            v_target_mv = POWER_VOUT_MAX_MV;
        }
    }

    uint32_t dac_cc = PWM_DAC_GetVoltage01Mv(PWM_DAC_CH_CC);
    uint32_t iref_01mv = (dac_cc * POWER_IREF_GAIN_X10000 + 5000U) / 10000U + POWER_IREF_OFFSET_01MV;
    uint32_t i_target_ma = (iref_01mv * 100U) / ADC_Monitor_GetIsenseMvPerA();

    const AdcMeasure_t *m = ADC_Monitor_GetData();
    if (i_target_ma > 200U && (m->iout_ma * 100U) >= (i_target_ma * 95U) &&
        (m->vout_mv + 500U) < v_target_mv)
    {
        return 1U;
    }
    return 0U;
}

/**
 * @brief  按当前检流灵敏度推算 DAC_CC 满量程对应的最大可设限流值（单位 mA）
 */
uint32_t Power_GetMaxIoutMa(void)
{
    uint32_t iref_max_01mv = (PWM_DAC_VREF_01MV * POWER_IREF_GAIN_X10000 + 5000U) / 10000U
                             + POWER_IREF_OFFSET_01MV;
    return (iref_max_01mv * 100U) / ADC_Monitor_GetIsenseMvPerA();
}

/**
 * @brief  读取软件过压保护 (OVP) 阈值（单位 mV）
 */
uint32_t Power_GetOvpLimitMv(void) { return s_ovp_limit_mv; }

/**
 * @brief  设置软件过压保护 (OVP) 阈值（合法范围 40000 ~ 95000 mV）
 * @return 1: 设置成功; 0: 越界
 */
uint8_t  Power_SetOvpLimitMv(uint32_t mv)
{
    if (mv < 40000U || mv > 95000U) return 0U;
    s_ovp_limit_mv = mv;
    return 1U;
}

/**
 * @brief  读取软件过流保护 (OCP) 阈值（单位 mA）
 */
uint32_t Power_GetOcpLimitMa(void) { return s_ocp_limit_ma; }

/**
 * @brief  设置软件过流保护 (OCP) 阈值（合法范围 1000 ~ 35000 mA）
 * @return 1: 设置成功; 0: 越界
 */
uint8_t  Power_SetOcpLimitMa(uint32_t ma)
{
    if (ma < 1000U || ma > 35000U) return 0U;
    s_ocp_limit_ma = ma;
    return 1U;
}

/**
 * @brief  读取软件过温保护 (OTP) 阈值（单位 0.1°C）
 */
int16_t Power_GetOtpLimit01C(void) { return s_otp_limit_01c; }

/**
 * @brief  设置软件过温保护 (OTP) 阈值（合法范围 500 ~ 1150，即 50.0 ~ 115.0°C）
 * @return 1: 设置成功; 0: 越界
 */
uint8_t Power_SetOtpLimit01C(int16_t t_01c)
{
    if (t_01c < 500 || t_01c > 1150) return 0U;
    s_otp_limit_01c = t_01c;
    return 1U;
}

/* ======================== 输出电压多点分段校准表管理 ======================== */

/**
 * @brief  校验整张多点校准表的合法性（点数、幅值、严格单调性、每段局部斜率）
 * @return 1: 合法; 0: 存在越界、非单调或局部斜率异常
 */
uint8_t Power_VoutCal_ValidateTable(const PowerVoutCalPoint_t *pts, uint8_t count)
{
    if (count == 0U)
    {
        return 1U;
    }
    if (pts == NULL || count < 2U || count > POWER_VOUT_CAL_MAX_POINTS)
    {
        return 0U;
    }

    uint8_t has_adc_any = 0U;
    uint8_t has_adc_all = 1U;
    for (uint8_t i = 0U; i < count; i++)
    {
        if (pts[i].vout_mv < POWER_VOUT_CAL_V_MIN_MV ||
            pts[i].vout_mv > POWER_VOUT_CAL_V_MAX_MV ||
            pts[i].dac_01mv > PWM_DAC_VREF_01MV ||
            pts[i].adc_raw > 4095U)
        {
            return 0U;
        }
        if (pts[i].adc_raw > 0U)
        {
            has_adc_any = 1U;
        }
        else
        {
            has_adc_all = 0U;
        }
    }

    /* ADC 原始值要么全部未提供(0)，要么全部有效且随电压严格递增 */
    if (has_adc_any != 0U && has_adc_all == 0U)
    {
        return 0U;
    }

    for (uint8_t i = 0U; i < (uint8_t)(count - 1U); i++)
    {
        if (pts[i + 1U].vout_mv <= pts[i].vout_mv)
        {
            return 0U;
        }
        uint32_t dv_mv = pts[i + 1U].vout_mv - pts[i].vout_mv;
        if (dv_mv < POWER_VOUT_CAL_MIN_STEP_MV)
        {
            return 0U;
        }
        if (pts[i].dac_01mv <= pts[i + 1U].dac_01mv)
        {
            return 0U;
        }
        if (has_adc_all != 0U && pts[i + 1U].adc_raw <= pts[i].adc_raw)
        {
            return 0U;
        }
        uint32_t dd_01mv = (uint32_t)(pts[i].dac_01mv - pts[i + 1U].dac_01mv);
        uint64_t slope_x10000 = ((uint64_t)dv_mv * 100000ULL) / (uint64_t)dd_01mv;
        if (slope_x10000 < (uint64_t)POWER_VOUT_CAL_SLOPE_MIN ||
            slope_x10000 > (uint64_t)POWER_VOUT_CAL_SLOPE_MAX)
        {
            return 0U;
        }
    }

    return 1U;
}

/**
 * @brief  向 RAM 暂存区写入单个校准点（不立即改变生效表，待 Commit/Save 时整体校验生效）
 * @param  idx         点索引 (0 ~ total_count-1)
 * @param  total_count 总点数 (0 表示清空表；否则 2 ~ POWER_VOUT_CAL_MAX_POINTS)
 * @param  vout_mv     高精度仪表实测电压 (mV)
 * @param  dac_01mv    对应的原始 DAC_CV 设定值 (0.1mV)
 * @param  adc_raw     对应的 ADC_CH_VOUT 滤波原始值 (0~4095，0 表示不启用 ADC 分段校准)
 * @return 1: 暂存成功; 0: 参数越界
 */
uint8_t Power_VoutCal_StagePoint(uint8_t idx, uint8_t total_count, uint32_t vout_mv, uint16_t dac_01mv, uint16_t adc_raw)
{
    if (total_count == 0U)
    {
        s_vout_cal_staging_cnt = 0U;
        s_vout_cal_staging_mask = 0U;
        s_vout_cal_staging_dirty = 1U;
        return 1U;
    }

    if (total_count < 2U || total_count > POWER_VOUT_CAL_MAX_POINTS || idx >= total_count)
    {
        return 0U;
    }
    if (vout_mv < POWER_VOUT_CAL_V_MIN_MV ||
        vout_mv > POWER_VOUT_CAL_V_MAX_MV ||
        dac_01mv > PWM_DAC_VREF_01MV ||
        adc_raw > 4095U)
    {
        return 0U;
    }

    if (idx == 0U || total_count != s_vout_cal_staging_cnt)
    {
        s_vout_cal_staging_cnt = total_count;
        s_vout_cal_staging_mask = 0U;
    }

    s_vout_cal_staging[idx].vout_mv = vout_mv;
    s_vout_cal_staging[idx].dac_01mv = dac_01mv;
    s_vout_cal_staging[idx].adc_raw = adc_raw;
    s_vout_cal_staging_mask |= (uint16_t)(1U << idx);
    s_vout_cal_staging_dirty = 1U;
    return 1U;
}

/**
 * @brief  校验 RAM 暂存表完整性与单调性/斜率，通过后提交为当前生效表
 * @return 1: 提交成功（或无待提交修改）; 0: 暂存表不完整或校验失败
 */
uint8_t Power_VoutCal_CommitStaging(void)
{
    if (s_vout_cal_staging_dirty == 0U)
    {
        return 1U;
    }

    if (s_vout_cal_staging_cnt > 0U)
    {
        uint16_t full_mask = (s_vout_cal_staging_cnt >= 16U)
                             ? 0xFFFFU
                             : (uint16_t)((1U << s_vout_cal_staging_cnt) - 1U);
        if (s_vout_cal_staging_mask != full_mask)
        {
            /* 清理残缺暂存态并拒绝保存，避免半途断连后永久阻塞后续普通参数存 Flash */
            s_vout_cal_staging_dirty = 0U;
            s_vout_cal_staging_mask = 0U;
            return 0U;
        }
    }

    if (Power_VoutCal_ValidateTable(s_vout_cal_staging, s_vout_cal_staging_cnt) == 0U)
    {
        s_vout_cal_staging_dirty = 0U;
        s_vout_cal_staging_mask = 0U;
        return 0U;
    }

    s_vout_cal_active_cnt = s_vout_cal_staging_cnt;
    if (s_vout_cal_active_cnt > 0U)
    {
        memcpy(s_vout_cal_active, s_vout_cal_staging,
               (size_t)s_vout_cal_active_cnt * sizeof(PowerVoutCalPoint_t));
    }
    s_vout_cal_staging_dirty = 0U;
    return 1U;
}

/**
 * @brief  上电从 Flash 加载已校验的多点校准表至生效区
 * @return 1: 加载成功; 0: 表格校验失败（保持未启用状态）
 */
uint8_t Power_VoutCal_LoadTable(const PowerVoutCalPoint_t *pts, uint8_t count)
{
    if (Power_VoutCal_ValidateTable(pts, count) == 0U)
    {
        return 0U;
    }

    s_vout_cal_active_cnt = count;
    if (count > 0U)
    {
        memcpy(s_vout_cal_active, pts, (size_t)count * sizeof(PowerVoutCalPoint_t));
    }
    s_vout_cal_staging_cnt = count;
    s_vout_cal_staging_mask = 0U;
    s_vout_cal_staging_dirty = 0U;
    return 1U;
}

/**
 * @brief  清空当前生效表与暂存表，回退至标称理论公式
 */
void Power_VoutCal_Reset(void)
{
    s_vout_cal_active_cnt = 0U;
    s_vout_cal_staging_cnt = 0U;
    s_vout_cal_staging_mask = 0U;
    s_vout_cal_staging_dirty = 0U;
}

/**
 * @brief  获取当前生效多点校准表的点数（0 表示未启用）
 */
uint8_t Power_VoutCal_GetCount(void)
{
    return s_vout_cal_active_cnt;
}

/**
 * @brief  读取当前生效多点校准表第 idx 项
 * @return 1: 读取成功; 0: 索引越界或参数为空
 */
uint8_t Power_VoutCal_GetPoint(uint8_t idx, PowerVoutCalPoint_t *out)
{
    if (out == NULL || idx >= s_vout_cal_active_cnt)
    {
        return 0U;
    }
    *out = s_vout_cal_active[idx];
    return 1U;
}

/**
 * @brief  使用多点校准表将 ADC_CH_VOUT 滤波原始值换算为精确输出电压 (mV)
 * @note   低于首点时在 (0, 0) ~ (adc0, v0) 间线性过渡确保空载归零；高于末点按末段斜率外推保障 OVP 精度
 * @return 1: 使用多点表换算成功; 0: 未启用或未采集 ADC 原始值（调用方应回退标称分压公式）
 */
uint8_t Power_VoutCal_AdcRawToMv(uint16_t adc_raw, uint32_t *out_mv)
{
    if (out_mv == NULL || s_vout_cal_active_cnt < 2U || s_vout_cal_active[0].adc_raw == 0U)
    {
        return 0U;
    }

    if (adc_raw == 0U)
    {
        *out_mv = 0U;
        return 1U;
    }

    uint8_t n = s_vout_cal_active_cnt;

    /* 低于最低校准点：从原点 (0, 0) 线性插值到首点，保证待机/残压单调归零 */
    if (adc_raw < s_vout_cal_active[0].adc_raw)
    {
        uint32_t a0 = s_vout_cal_active[0].adc_raw;
        uint32_t v0 = s_vout_cal_active[0].vout_mv;
        *out_mv = (uint32_t)(((uint64_t)adc_raw * (uint64_t)v0 + (a0 / 2U)) / a0);
        return 1U;
    }

    uint8_t idx = (uint8_t)(n - 2U);
    if (adc_raw <= s_vout_cal_active[n - 1U].adc_raw)
    {
        for (uint8_t i = 0U; i < (uint8_t)(n - 1U); i++)
        {
            if (adc_raw <= s_vout_cal_active[i + 1U].adc_raw)
            {
                idx = i;
                break;
            }
        }
    }

    int64_t a0 = (int64_t)s_vout_cal_active[idx].adc_raw;
    int64_t a1 = (int64_t)s_vout_cal_active[idx + 1U].adc_raw;
    int64_t v0 = (int64_t)s_vout_cal_active[idx].vout_mv;
    int64_t v1 = (int64_t)s_vout_cal_active[idx + 1U].vout_mv;

    int64_t da_seg = a1 - a0;
    int64_t dv_seg = v1 - v0;
    int64_t da_req = (int64_t)adc_raw - a0;
    int64_t num = da_req * dv_seg;
    int64_t delta = (num >= 0) ? ((num + (da_seg / 2)) / da_seg)
                               : ((num - (da_seg / 2)) / da_seg);
    int64_t res = v0 + delta;
    if (res < 0)
    {
        res = 0;
    }
    *out_mv = (uint32_t)res;
    return 1U;
}
