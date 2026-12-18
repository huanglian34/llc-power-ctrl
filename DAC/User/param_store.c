#include "param_store.h"
#include "adc_monitor.h"
#include "power_ctrl.h"
#include "pwm_dac.h"
#include <stddef.h>
#include <string.h>

#define PARAM_STORE_MAGIC           0x4C4C4331U /* "LLC1" */
#define PARAM_STORE_VERSION         2U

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

/**
 * @brief  计算校准存储块的 Modbus CRC16 校验值（多项式 0xA001）
 * @param  data 待校验数据首地址
 * @param  len  字节长度
 * @return 16 位 CRC 校验码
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

/**
 * @brief  上电从片内 Flash 末页加载校准参数并应用到 DAC 与 ADC 模块
 * @return 1: 魔数/版本/CRC 校验通过并已加载; 0: Flash 无有效记录（保持出厂默认）
 */
uint8_t ParamStore_Load(void)
{
    CalibStore_t cfg;
    memcpy(&cfg, (const void *)PARAM_STORE_FLASH_ADDR, sizeof(cfg));

    /* 校验魔数与结构体版本号，过滤空白 Flash (0xFFFFFFFF) 或不兼容旧格式 */
    if (cfg.magic != PARAM_STORE_MAGIC || cfg.version != PARAM_STORE_VERSION)
    {
        return 0U;
    }

    /* 校验数据完整性，防止异常掉电导致半截脏数据生效 */
    uint16_t calc = store_crc16((const uint8_t *)&cfg, (uint16_t)offsetof(CalibStore_t, crc16));
    if (calc != cfg.crc16)
    {
        return 0U;
    }

    (void)PWM_DAC_SetGainX10000(PWM_DAC_CH_CV, cfg.dac_gain_x10000[PWM_DAC_CH_CV]);
    (void)PWM_DAC_SetOffset01Mv(PWM_DAC_CH_CV, cfg.dac_offset_01mv[PWM_DAC_CH_CV]);
    (void)PWM_DAC_SetGainX10000(PWM_DAC_CH_CC, cfg.dac_gain_x10000[PWM_DAC_CH_CC]);
    (void)PWM_DAC_SetOffset01Mv(PWM_DAC_CH_CC, cfg.dac_offset_01mv[PWM_DAC_CH_CC]);
    /* VDDA 每次上电由内部 1.2V VREFINT 自动反推，不从 Flash 覆盖 */
    (void)ADC_Monitor_SetIsenseMvPerA(cfg.isense_mv_per_a);
    (void)Power_VoutCal_LoadTable(cfg.vout_cal_pts, cfg.vout_cal_count);

    return 1U;
}

/**
 * @brief  将当前 RAM 中的 DAC/ADC 校准参数擦写保存到 Flash 末页并回读校验
 * @note   仅允许在 POWER_STATE_STANDBY 待机态执行，擦写期间会短暂阻塞 CPU 取指
 * @return 1: 写入并回读校验成功; 0: 状态不合法或擦写失败
 */
uint8_t ParamStore_Save(void)
{
    /* 严禁在 LLC 运行或软启期间擦写 Flash，避免 CPU 暂停取指影响保护环路 */
    if (Power_GetState() != POWER_STATE_STANDBY)
    {
        return 0U;
    }

    /* 若上位机向暂存区写入了新多点校准表，先做完整性/单调性/局部斜率校验，不通过则拒绝刷写 Flash */
    if (Power_VoutCal_CommitStaging() == 0U)
    {
        return 0U;
    }

    /* 1. 打包当前生效校准参数并计算 CRC16 */
    CalibStore_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.magic = PARAM_STORE_MAGIC;
    cfg.version = PARAM_STORE_VERSION;
    cfg.vout_cal_count = Power_VoutCal_GetCount();
    cfg.dac_gain_x10000[PWM_DAC_CH_CV] = PWM_DAC_GetGainX10000(PWM_DAC_CH_CV);
    cfg.dac_offset_01mv[PWM_DAC_CH_CV] = PWM_DAC_GetOffset01Mv(PWM_DAC_CH_CV);
    cfg.dac_gain_x10000[PWM_DAC_CH_CC] = PWM_DAC_GetGainX10000(PWM_DAC_CH_CC);
    cfg.dac_offset_01mv[PWM_DAC_CH_CC] = PWM_DAC_GetOffset01Mv(PWM_DAC_CH_CC);
    cfg.vdda_mv = ADC_Monitor_GetVddaMv();
    cfg.isense_mv_per_a = ADC_Monitor_GetIsenseMvPerA();
    for (uint8_t i = 0U; i < cfg.vout_cal_count && i < POWER_VOUT_CAL_MAX_POINTS; i++)
    {
        (void)Power_VoutCal_GetPoint(i, &cfg.vout_cal_pts[i]);
    }
    cfg.crc16 = store_crc16((const uint8_t *)&cfg, (uint16_t)offsetof(CalibStore_t, crc16));

    FLASH_EraseInitTypeDef erase_cfg;
    uint32_t page_err = 0U;
    erase_cfg.TypeErase = FLASH_TYPEERASE_PAGES;
    erase_cfg.PageAddress = PARAM_STORE_FLASH_ADDR;
    erase_cfg.NbPages = 1U;

    /* 2. 解锁 Flash，整页擦除后按半字 (16-bit) 逐项编程 */
    if (HAL_FLASH_Unlock() != HAL_OK)
    {
        return 0U;
    }

    HAL_StatusTypeDef st = HAL_FLASHEx_Erase(&erase_cfg, &page_err);
    if (st == HAL_OK)
    {
        const uint16_t *hw = (const uint16_t *)&cfg;
        uint32_t count = (uint32_t)(sizeof(cfg) / sizeof(uint16_t));
        for (uint32_t i = 0U; i < count; i++)
        {
            st = HAL_FLASH_Program(FLASH_TYPEPROGRAM_HALFWORD,
                                   PARAM_STORE_FLASH_ADDR + (i * 2U),
                                   (uint64_t)hw[i]);
            if (st != HAL_OK)
            {
                break;
            }
        }
    }

    (void)HAL_FLASH_Lock();

    if (st != HAL_OK)
    {
        return 0U;
    }

    /* 回读校验，确保 Flash 写入完全一致 */
    return (memcmp(&cfg, (const void *)PARAM_STORE_FLASH_ADDR, sizeof(cfg)) == 0) ? 1U : 0U;
}

/**
 * @brief  将 DAC 校准参数恢复为出厂默认宏并写入 Flash 持久化
 * @note   仅在 POWER_STATE_STANDBY 待机态允许执行
 * @return 1: 恢复并保存成功; 0: 非待机态或保存失败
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
