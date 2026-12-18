#include "fan_ctrl.h"
#include "adc_monitor.h"
#include "tim.h"

#define FAN_POLL_PERIOD_MS      200U

static FanMode_t s_mode = FAN_MODE_AUTO;
static uint8_t   s_duty_pct = 0U;
static uint8_t   s_auto_running = 0U;
static uint32_t  s_last_tick = 0U;

/**
 * @brief  将百分比占空比换算为 TIM2_CH2 比较值并更新风扇 PWM 输出
 * @param  duty_pct 目标占空比 (0 ~ FAN_DUTY_MAX_PCT, %)
 */
static void apply_pwm_duty(uint8_t duty_pct)
{
    if (duty_pct > FAN_DUTY_MAX_PCT)
    {
        duty_pct = FAN_DUTY_MAX_PCT;
    }
    s_duty_pct = duty_pct;

    /* 四舍五入换算 CCR 比较值 */
    uint32_t period = __HAL_TIM_GET_AUTORELOAD(&htim2) + 1U;
    uint32_t ccr = (period * duty_pct + 50U) / 100U;
    __HAL_TIM_SET_COMPARE(&htim2, TIM_CHANNEL_2, ccr);
}

/**
 * @brief  初始化风扇控制模块：默认自动温控模式、初始 0% 占空比并启动 TIM2_CH2 PWM
 */
void Fan_Init(void)
{
    s_mode = FAN_MODE_AUTO;
    s_auto_running = 0U;
    s_last_tick = HAL_GetTick();

    apply_pwm_duty(0U);
    HAL_TIM_PWM_Start(&htim2, TIM_CHANNEL_2);
}

/**
 * @brief  切换风扇为自动温控模式
 */
void Fan_SetAuto(void)
{
    s_mode = FAN_MODE_AUTO;
}

/**
 * @brief  切换风扇为手动模式并立即按指定占空比输出
 * @param  duty_pct 手动占空比 (0 ~ 100, %)
 */
void Fan_SetManualDuty(uint8_t duty_pct)
{
    s_mode = FAN_MODE_MANUAL;
    apply_pwm_duty(duty_pct);
}

/**
 * @brief  获取当前风扇控制模式（自动 / 手动）
 */
FanMode_t Fan_GetMode(void)
{
    return s_mode;
}

/**
 * @brief  获取当前生效的风扇 PWM 占空比 (0 ~ 100, %)
 */
uint8_t Fan_GetDutyPct(void)
{
    return s_duty_pct;
}

/**
 * @brief  风扇温控周期调度任务（主循环非阻塞调用，200 ms 节拍）
 * @note   仅在自动模式下生效：采用启停迟滞防抖 + 线性温控调速；NTC 全异常时强制满速
 */
void Fan_Process(void)
{
    if (s_mode != FAN_MODE_AUTO)
    {
        return;
    }

    uint32_t now = HAL_GetTick();
    if ((now - s_last_tick) < FAN_POLL_PERIOD_MS)
    {
        return;
    }
    s_last_tick = now;

    int16_t max_t = ADC_Monitor_GetMaxTemp01C();

    /* 若两路 NTC 均异常（开路/短路），出于热安全考虑强制满速散热 */
    if (max_t == ADC_TEMP_INVALID)
    {
        s_auto_running = 1U;
        apply_pwm_duty(FAN_DUTY_MAX_PCT);
        return;
    }

    /* 1. 启停迟滞控制：避免温度在起转阈值附近来回启停 */
    if (s_auto_running == 0U)
    {
        if (max_t < FAN_TEMP_START_01C)
        {
            apply_pwm_duty(0U);
            return;
        }
        s_auto_running = 1U;
    }
    else
    {
        if (max_t <= FAN_TEMP_STOP_01C)
        {
            s_auto_running = 0U;
            apply_pwm_duty(0U);
            return;
        }
    }

    /* 2. 起转与满速区间内线性插值计算目标占空比 */
    if (max_t >= FAN_TEMP_FULL_01C)
    {
        apply_pwm_duty(FAN_DUTY_MAX_PCT);
    }
    else if (max_t <= FAN_TEMP_START_01C)
    {
        apply_pwm_duty(FAN_DUTY_MIN_PCT);
    }
    else
    {
        int32_t span_t = FAN_TEMP_FULL_01C - FAN_TEMP_START_01C;
        int32_t span_d = (int32_t)(FAN_DUTY_MAX_PCT - FAN_DUTY_MIN_PCT);
        int32_t duty = (int32_t)FAN_DUTY_MIN_PCT + ((int32_t)(max_t - FAN_TEMP_START_01C) * span_d) / span_t;
        apply_pwm_duty((uint8_t)duty);
    }
}
