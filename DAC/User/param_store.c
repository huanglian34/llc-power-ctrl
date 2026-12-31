#include "param_store.h"
#include "adc_monitor.h"
#include "fan_ctrl.h"
#include "power_ctrl.h"
#include "pwm_dac.h"
#include <stddef.h>
#include <string.h>

#define PARAM_STORE_MAGIC           0x4C4C4331U /* "LLC1" */
#define PARAM_STORE_VERSION         2U
#define USER_CFG_MAGIC              0x55434647U /* "UCFG" */
#define USER_CFG_VERSION            1U

typedef struct
{
    uint32_t            magic;
    uint16_t            version;
    uint8_t             vout_cal_count;
    uint8_t             reserved;
    uint16_t            dac_gain_x10000[PWM_DAC_CH_COUNT];
    int16_t             dac_offset_01mv[PWM_DAC_CH_COUNT];
    uint16_t            vdda_mv;
    uint16_t            isense_mv_per_a;
    PowerVoutCalPoint_t vout_cal_pts[POWER_VOUT_CAL_MAX_POINTS];
    uint16_t            crc16;
    uint16_t            pad;
} CalibStore_t;

typedef struct
{
    uint32_t magic;
    uint16_t version;
    uint16_t seq;
    uint32_t ovp_limit_mv;
    uint32_t ocp_limit_ma;
    int16_t  otp_limit_01c;
    uint16_t reserved0;
    uint32_t boot_vout_mv;
    uint32_t boot_iout_ma;
    uint8_t  fan_mode;
    uint8_t  fan_manual_duty;
    uint16_t crc16;
} UserCfgRecord_t;

typedef char calib_store_fits_zone[(sizeof(CalibStore_t) <= (USER_CFG_FLASH_ADDR - PARAM_STORE_FLASH_ADDR)) ? 1 : -1];
typedef char user_cfg_exact_size[(sizeof(UserCfgRecord_t) == USER_CFG_SLOT_SIZE) ? 1 : -1];

/**
 * @brief  计算存储块的 Modbus CRC16 校验值（多项式 0xA001）
 */
static uint16_t store_crc16(const uint8_t *data, uint16_t len)
{
    uint16_t crc = 0xFFFFU;
    for (uint16_t i = 0U; i < len; i++)
    {
        crc ^= (uint16_t)data[i];
        for (uint8_t b = 0U; b < 8U; b++)
        {
            if ((crc & 0x0001U) != 0U)
            {
                crc = (uint16_t)((crc >> 1U) ^ 0xA001U);
            }
            else
            {
                crc >>= 1U;
            }
        }
    }
    return crc;
}

static uint8_t is_slot_blank(uint32_t addr, uint32_t size)
{
    const uint16_t *hw = (const uint16_t *)addr;
    uint32_t count = size / sizeof(uint16_t);
    for (uint32_t i = 0U; i < count; i++)
    {
        if (hw[i] != 0xFFFFU)
        {
            return 0U;
        }
    }
    return 1U;
}

static uint8_t flash_program_struct(uint32_t addr, const void *data, uint32_t size)
{
    const uint16_t *hw = (const uint16_t *)data;
    uint32_t count = size / sizeof(uint16_t);
    for (uint32_t i = 0U; i < count; i++)
    {
        if (HAL_FLASH_Program(FLASH_TYPEPROGRAM_HALFWORD,
                              addr + (i * 2U),
                              (uint64_t)hw[i]) != HAL_OK)
        {
            return 0U;
        }
    }
    return (memcmp(data, (const void *)addr, size) == 0) ? 1U : 0U;
}

static uint8_t read_valid_calib(CalibStore_t *out)
{
    CalibStore_t cfg;
    memcpy(&cfg, (const void *)PARAM_STORE_FLASH_ADDR, sizeof(cfg));
    if (cfg.magic != PARAM_STORE_MAGIC || cfg.version != PARAM_STORE_VERSION)
    {
        return 0U;
    }
    uint16_t calc = store_crc16((const uint8_t *)&cfg, (uint16_t)offsetof(CalibStore_t, crc16));
    if (calc != cfg.crc16)
    {
        return 0U;
    }
    if (out != NULL)
    {
        *out = cfg;
    }
    return 1U;
}

static uint8_t read_latest_user_cfg(UserCfgRecord_t *out, uint8_t *next_blank_slot)
{
    uint8_t found = 0U;
    uint8_t first_blank = USER_CFG_SLOT_COUNT;
    UserCfgRecord_t best;
    memset(&best, 0, sizeof(best));

    for (uint8_t i = 0U; i < USER_CFG_SLOT_COUNT; i++)
    {
        uint32_t addr = USER_CFG_FLASH_ADDR + ((uint32_t)i * USER_CFG_SLOT_SIZE);
        if (is_slot_blank(addr, USER_CFG_SLOT_SIZE) != 0U)
        {
            if (first_blank == USER_CFG_SLOT_COUNT)
            {
                first_blank = i;
            }
            continue;
        }

        UserCfgRecord_t rec;
        memcpy(&rec, (const void *)addr, sizeof(rec));
        if (rec.magic != USER_CFG_MAGIC || rec.version != USER_CFG_VERSION)
        {
            continue;
        }
        uint16_t calc = store_crc16((const uint8_t *)&rec, (uint16_t)offsetof(UserCfgRecord_t, crc16));
        if (calc != rec.crc16)
        {
            continue;
        }

        if (found == 0U || ((int16_t)(rec.seq - best.seq) > 0))
        {
            best = rec;
            found = 1U;
        }
    }

    if (next_blank_slot != NULL)
    {
        *next_blank_slot = first_blank;
    }
    if (found != 0U && out != NULL)
    {
        *out = best;
    }
    return found;
}

static void pack_current_calib(CalibStore_t *cfg)
{
    memset(cfg, 0, sizeof(*cfg));
    cfg->magic = PARAM_STORE_MAGIC;
    cfg->version = PARAM_STORE_VERSION;
    cfg->vout_cal_count = Power_VoutCal_GetCount();
    cfg->dac_gain_x10000[PWM_DAC_CH_CV] = PWM_DAC_GetGainX10000(PWM_DAC_CH_CV);
    cfg->dac_offset_01mv[PWM_DAC_CH_CV] = PWM_DAC_GetOffset01Mv(PWM_DAC_CH_CV);
    cfg->dac_gain_x10000[PWM_DAC_CH_CC] = PWM_DAC_GetGainX10000(PWM_DAC_CH_CC);
    cfg->dac_offset_01mv[PWM_DAC_CH_CC] = PWM_DAC_GetOffset01Mv(PWM_DAC_CH_CC);
    cfg->vdda_mv = ADC_Monitor_GetVddaMv();
    cfg->isense_mv_per_a = ADC_Monitor_GetIsenseMvPerA();
    for (uint8_t i = 0U; i < cfg->vout_cal_count && i < POWER_VOUT_CAL_MAX_POINTS; i++)
    {
        (void)Power_VoutCal_GetPoint(i, &cfg->vout_cal_pts[i]);
    }
    cfg->crc16 = store_crc16((const uint8_t *)cfg, (uint16_t)offsetof(CalibStore_t, crc16));
}

static void pack_current_user_cfg(UserCfgRecord_t *rec, uint16_t next_seq)
{
    memset(rec, 0, sizeof(*rec));
    rec->magic = USER_CFG_MAGIC;
    rec->version = USER_CFG_VERSION;
    rec->seq = next_seq;
    rec->ovp_limit_mv = Power_GetOvpLimitMv();
    rec->ocp_limit_ma = Power_GetOcpLimitMa();
    rec->otp_limit_01c = Power_GetOtpLimit01C();
    rec->boot_vout_mv = Power_GetTargetVoutMv();
    rec->boot_iout_ma = Power_GetTargetIoutMa();
    rec->fan_mode = (Fan_GetMode() == FAN_MODE_MANUAL) ? 1U : 0U;
    rec->fan_manual_duty = (rec->fan_mode != 0U) ? Fan_GetDutyPct() : 0U;
    rec->crc16 = store_crc16((const uint8_t *)rec, (uint16_t)offsetof(UserCfgRecord_t, crc16));
}

/* 整页擦除后按需回写校准区与用户配置槽 0，确保互不误抹 */
static uint8_t write_full_page(const CalibStore_t *calib, const UserCfgRecord_t *user_cfg)
{
    FLASH_EraseInitTypeDef erase_cfg;
    uint32_t page_err = 0U;
    erase_cfg.TypeErase = FLASH_TYPEERASE_PAGES;
    erase_cfg.PageAddress = PARAM_STORE_FLASH_ADDR;
    erase_cfg.NbPages = 1U;

    if (HAL_FLASH_Unlock() != HAL_OK)
    {
        return 0U;
    }

    uint8_t ok = 0U;
    if (HAL_FLASHEx_Erase(&erase_cfg, &page_err) == HAL_OK)
    {
        ok = 1U;
        if (calib != NULL)
        {
            ok = flash_program_struct(PARAM_STORE_FLASH_ADDR, calib, sizeof(*calib));
        }
        if (ok != 0U && user_cfg != NULL)
        {
            ok = flash_program_struct(USER_CFG_FLASH_ADDR, user_cfg, sizeof(*user_cfg));
        }
    }

    (void)HAL_FLASH_Lock();
    return ok;
}

/**
 * @brief  上电从片内 Flash 末页加载校准参数与最新用户配置并应用
 * @return bit0: 校准区有效; bit1: 用户配置区有效
 */
uint8_t ParamStore_Load(void)
{
    uint8_t loaded = 0U;
    CalibStore_t calib;

    if (read_valid_calib(&calib) != 0U)
    {
        (void)PWM_DAC_SetGainX10000(PWM_DAC_CH_CV, calib.dac_gain_x10000[PWM_DAC_CH_CV]);
        (void)PWM_DAC_SetOffset01Mv(PWM_DAC_CH_CV, calib.dac_offset_01mv[PWM_DAC_CH_CV]);
        (void)PWM_DAC_SetGainX10000(PWM_DAC_CH_CC, calib.dac_gain_x10000[PWM_DAC_CH_CC]);
        (void)PWM_DAC_SetOffset01Mv(PWM_DAC_CH_CC, calib.dac_offset_01mv[PWM_DAC_CH_CC]);
        /* VDDA 每次上电由内部 1.2V VREFINT 自动反推，不从 Flash 覆盖 */
        (void)ADC_Monitor_SetIsenseMvPerA(calib.isense_mv_per_a);
        (void)Power_VoutCal_LoadTable(calib.vout_cal_pts, calib.vout_cal_count);
        loaded |= 0x01U;
    }

    UserCfgRecord_t user_cfg;
    if (read_latest_user_cfg(&user_cfg, NULL) != 0U)
    {
        (void)Power_SetOvpLimitMv(user_cfg.ovp_limit_mv);
        (void)Power_SetOcpLimitMa(user_cfg.ocp_limit_ma);
        (void)Power_SetOtpLimit01C(user_cfg.otp_limit_01c);
        /* 预置开机目标 V/I 至 DAC（此时 MCU_BLK 仍为 HIGH，主输出保持安全关断） */
        Power_SetTargetVoutMv(user_cfg.boot_vout_mv);
        Power_SetTargetIoutMa(user_cfg.boot_iout_ma);
        if (user_cfg.fan_mode == 1U && user_cfg.fan_manual_duty <= 100U)
        {
            Fan_SetManualDuty(user_cfg.fan_manual_duty);
        }
        else
        {
            Fan_SetAuto();
        }
        loaded |= 0x02U;
    }

    return loaded;
}

/**
 * @brief  将当前 RAM 中的 DAC/ADC 校准参数保存到 Flash（保留最新用户配置）
 */
uint8_t ParamStore_Save(void)
{
    if (Power_GetState() != POWER_STATE_STANDBY)
    {
        return 0U;
    }
    if (Power_VoutCal_CommitStaging() == 0U)
    {
        return 0U;
    }

    CalibStore_t calib;
    pack_current_calib(&calib);

    UserCfgRecord_t user_cfg;
    const UserCfgRecord_t *user_ptr =
        (read_latest_user_cfg(&user_cfg, NULL) != 0U) ? &user_cfg : NULL;

    return write_full_page(&calib, user_ptr);
}

/**
 * @brief  将 DAC/VOUT 校准恢复为默认宏并写入 Flash（保留已有用户配置）
 */
uint8_t ParamStore_ResetCalib(void)
{
    if (Power_GetState() != POWER_STATE_STANDBY)
    {
        return 0U;
    }
    PWM_DAC_ResetCalib();
    Power_VoutCal_Reset();
    return ParamStore_Save();
}

/**
 * @brief  追加写入当前运行参数与开机预设值（空闲槽直写不擦页；满 24 槽再整页搬移擦除）
 */
uint8_t ParamStore_SaveUserCfg(void)
{
    if (Power_GetState() != POWER_STATE_STANDBY)
    {
        return 0U;
    }

    UserCfgRecord_t latest;
    uint8_t blank_slot = USER_CFG_SLOT_COUNT;
    uint8_t has_latest = read_latest_user_cfg(&latest, &blank_slot);
    uint16_t next_seq = (has_latest != 0U) ? (uint16_t)(latest.seq + 1U) : 1U;

    UserCfgRecord_t next_rec;
    pack_current_user_cfg(&next_rec, next_seq);

    /* 有空白槽时直接编程半字，无需整页擦除，也不影响 0x000 校准区 */
    if (blank_slot < USER_CFG_SLOT_COUNT)
    {
        uint32_t addr = USER_CFG_FLASH_ADDR + ((uint32_t)blank_slot * USER_CFG_SLOT_SIZE);
        if (HAL_FLASH_Unlock() != HAL_OK)
        {
            return 0U;
        }
        uint8_t ok = flash_program_struct(addr, &next_rec, sizeof(next_rec));
        (void)HAL_FLASH_Lock();
        return ok;
    }

    /* 24 槽已满：连同现有有效校准区一并打包，执行 1 次整页擦除后写回 */
    CalibStore_t calib;
    const CalibStore_t *calib_ptr = (read_valid_calib(&calib) != 0U) ? &calib : NULL;
    return write_full_page(calib_ptr, &next_rec);
}

/**
 * @brief  恢复保护阈值、开机预设 V/I 与风扇为出厂默认并写入 Flash（保留校准表）
 */
uint8_t ParamStore_ResetUserCfg(void)
{
    if (Power_GetState() != POWER_STATE_STANDBY)
    {
        return 0U;
    }

    (void)Power_SetOvpLimitMv(POWER_OVP_LIMIT_MV);
    (void)Power_SetOcpLimitMa(POWER_OCP_LIMIT_MA);
    (void)Power_SetOtpLimit01C(POWER_OTP_LIMIT_01C);
    Power_SetTargetVoutMv(POWER_VOUT_MIN_MV);
    Power_SetTargetIoutMa(0U);
    Fan_SetAuto();

    return ParamStore_SaveUserCfg();
}
