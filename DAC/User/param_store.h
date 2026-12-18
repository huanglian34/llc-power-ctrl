#ifndef __PARAM_STORE_H__
#define __PARAM_STORE_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* STM32F103C6T6 (32KB Flash, 1KB/页) 最后一页作为校准参数掉电存储区 */
#define PARAM_STORE_FLASH_ADDR      0x08007C00U

/* 上电加载已保存的校准参数（若有效返回 1，否则保持默认返回 0） */
uint8_t ParamStore_Load(void);

/* 保存当前 DAC 校准与 ADC 标定参数到 Flash（仅待机态允许，成功返回 1，失败返回 0） */
uint8_t ParamStore_Save(void);

/* 恢复 DAC 默认校准参数（待机态下同步写入 Flash，成功返回 1） */
uint8_t ParamStore_ResetCalib(void);

#ifdef __cplusplus
}
#endif

#endif /* __PARAM_STORE_H__ */
