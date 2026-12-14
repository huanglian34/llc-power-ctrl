#include "power_ctrl.h"
#include "adc_monitor.h"
#include "pwm_dac.h"

static PowerState_t s_state = POWER_STATE_STANDBY;
static uint8_t      s_fault_flags = POWER_FAULT_NONE;
static uint32_t     s_state_tick = 0U;

static uint32_t     s_ovp_start_tick = 0U;
static uint32_t     s_ocp_start_tick = 0U;
static uint32_t     s_otp_start_tick = 0U;

static uint32_t     s_ovp_limit_mv = POWER_OVP_LIMIT_MV;
static uint32_t     s_ocp_limit_ma = POWER_OCP_LIMIT_MA;
static int16_t      s_otp_limit_01c = POWER_OTP_LIMIT_01C;

/* 硬件极性：PB11 (MCU_BLK) = SET -> Q20导通 -> 光耦U28导通 -> 拉低原边BLK -> 关断LLC */
static void hw_llc_disable(void)
{
    HAL_GPIO_WritePin(MCU_BLK_GPIO_Port, MCU_BLK_Pin, GPIO_PIN_SET);
}

static void hw_llc_enable(void)
{
    HAL_GPIO_WritePin(MCU_BLK_GPIO_Port, MCU_BLK_Pin, GPIO_PIN_RESET);
}

static void trigger_fault(uint8_t fault_bit)
{
    hw_llc_disable();
    s_fault_flags |= fault_bit;
    s_state = POWER_STATE_FAULT;
}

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
}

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

void Power_Disable(void)
{
    hw_llc_disable();
    if (s_state != POWER_STATE_FAULT)
    {
        s_state = POWER_STATE_STANDBY;
    }
}

void Power_ClearFault(void)
{
    hw_llc_disable();
    s_fault_flags = POWER_FAULT_NONE;
    s_ovp_start_tick = 0U;
    s_ocp_start_tick = 0U;
    s_otp_start_tick = 0U;
    s_state = POWER_STATE_STANDBY;
}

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

    /* diff_mv <= 22732, diff_mv * 100000 <= 2.27e9 < UINT32_MAX，纯 32 位运算无溢出 */
    uint32_t diff_mv = POWER_VOUT_MAX_MV - vout_mv;
    uint32_t dac_01mv = (diff_mv * 100000U + (POWER_VOUT_SLOPE_X10000 / 2U))
                        / POWER_VOUT_SLOPE_X10000;
    PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CV, (uint16_t)dac_01mv);
}

void Power_SetTargetIoutMa(uint32_t iout_ma)
{
    if (iout_ma > 50000U)
    {
        iout_ma = 50000U;
    }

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

void Power_Process(void)
{
    uint32_t now = HAL_GetTick();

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

PowerState_t Power_GetState(void)
{
    return s_state;
}

uint8_t Power_GetFaultFlags(void)
{
    return s_fault_flags;
}

uint8_t Power_IsCcMode(void)
{
    if (s_state != POWER_STATE_RUNNING)
    {
        return 0U;
    }

    /* 由当前 DAC_CV/CC 推算目标输出电压与限流值 */
    uint32_t dac_cv = PWM_DAC_GetVoltage01Mv(PWM_DAC_CH_CV);
    uint32_t dac_cc = PWM_DAC_GetVoltage01Mv(PWM_DAC_CH_CC);
    uint32_t v_drop = (dac_cv * POWER_VOUT_SLOPE_X10000 + 50000U) / 100000U;
    uint32_t v_target_mv = (POWER_VOUT_MAX_MV > v_drop) ? (POWER_VOUT_MAX_MV - v_drop) : 0U;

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

uint32_t Power_GetMaxIoutMa(void)
{
    uint32_t iref_max_01mv = (PWM_DAC_VREF_01MV * POWER_IREF_GAIN_X10000 + 5000U) / 10000U
                             + POWER_IREF_OFFSET_01MV;
    return (iref_max_01mv * 100U) / ADC_Monitor_GetIsenseMvPerA();
}

uint32_t Power_GetOvpLimitMv(void) { return s_ovp_limit_mv; }
uint8_t  Power_SetOvpLimitMv(uint32_t mv)
{
    if (mv < 40000U || mv > 75000U) return 0U;
    s_ovp_limit_mv = mv;
    return 1U;
}

uint32_t Power_GetOcpLimitMa(void) { return s_ocp_limit_ma; }
uint8_t  Power_SetOcpLimitMa(uint32_t ma)
{
    if (ma < 1000U || ma > 35000U) return 0U;
    s_ocp_limit_ma = ma;
    return 1U;
}

int16_t Power_GetOtpLimit01C(void) { return s_otp_limit_01c; }
uint8_t Power_SetOtpLimit01C(int16_t t_01c)
{
    if (t_01c < 500 || t_01c > 1150) return 0U;
    s_otp_limit_01c = t_01c;
    return 1U;
}
