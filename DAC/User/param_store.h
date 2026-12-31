#ifndef __PARAM_STORE_H__
#define __PARAM_STORE_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* STM32F103C6T6 (32KB Flash, 1KB/页) 最后一页拆分为双区：
 *   0x08007C00 ~ 0x08007CFF (256 B): CalibStore_t 低频校准参数区 (V2 兼容)
 *   0x08007D00 ~ 0x08007FFF (768 B): UserCfgRecord_t 追加式环形区 (32 B * 24 槽)
 */
#define PARAM_STORE_FLASH_ADDR      0x08007C00U
#define USER_CFG_FLASH_ADDR         0x08007D00U
#define USER_CFG_SLOT_SIZE          32U
#define USER_CFG_SLOT_COUNT         24U

/* 上电加载已保存的校准参数与最新有效用户配置（返回 bit0=校准有效, bit1=用户配置有效） */
uint8_t ParamStore_Load(void);

/* 保存当前 DAC 校准与 ADC 标定参数到 Flash（保留已有用户配置，仅待机态允许） */
uint8_t ParamStore_Save(void);

/* 恢复 DAC 默认校准参数（保留已有用户配置，仅待机态允许） */
uint8_t ParamStore_ResetCalib(void);

/* 追加写入当前运行参数与开机预设值（OVP/OCP/OTP/targetV/targetI/fan，仅待机态允许） */
uint8_t ParamStore_SaveUserCfg(void);

/* 恢复默认运行参数与开机预设值并写入 Flash（保留已有校准表，仅待机态允许） */
uint8_t ParamStore_ResetUserCfg(void);

#ifdef __cplusplus
}
#endif

#endif /* __PARAM_STORE_H__ */
