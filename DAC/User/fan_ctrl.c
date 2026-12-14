#include "fan_ctrl.h"
#include "adc_monitor.h"
#include "tim.h"

#define FAN_POLL_PERIOD_MS      200U

static FanMode_t s_mode = FAN_MODE_AUTO;
static uint8_t   s_duty_pct = 0U;
static uint8_t   s_auto_running = 0U;
static uint32_t  s_last_tick = 0U;

static void apply_pwm_duty(uint8_t duty_pct)
{
    if (duty_pct > FAN_DUTY_MAX_PCT)
    {
        duty_pct = FAN_DUTY_MAX_PCT;
    }
    s_duty_pct = duty_pct;

    uint32_t period = __HAL_TIM_GET_AUTORELOAD(&htim2) + 1U;
    uint32_t ccr = (period * duty_pct + 50U) / 100U;
    __HAL_TIM_SET_COMPARE(&htim2, TIM_CHANNEL_2, ccr);
}

void Fan_Init(void)
{
    s_mode = FAN_MODE_AUTO;
    s_auto_running = 0U;
    s_last_tick = HAL_GetTick();

    apply_pwm_duty(0U);
    HAL_TIM_PWM_Start(&htim2, TIM_CHANNEL_2);
}

void Fan_SetAuto(void)
{
    s_mode = FAN_MODE_AUTO;
}

void Fan_SetManualDuty(uint8_t duty_pct)
{
    s_mode = FAN_MODE_MANUAL;
    apply_pwm_duty(duty_pct);
}

FanMode_t Fan_GetMode(void)
{
    return s_mode;
}

uint8_t Fan_GetDutyPct(void)
{
    return s_duty_pct;
}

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
