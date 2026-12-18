#ifndef __BLE_CH9141_H__
#define __BLE_CH9141_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* 上电自动配置的蓝牙广播名称（CH9141K 从机模式最长 18 字符） */
#define BLE_DEVICE_NAME         "LLC_PWR"

void    BLE_Init(void);
void    BLE_SetAtMode(uint8_t enable_at);  /* 1: 拉低 BLE_AT 进 AT 模式; 0: 拉高进透传模式 */
uint8_t BLE_ReadByte(uint8_t *out_byte);   /* 非阻塞读取 1 字节，有数据返回 1，否则返回 0 */
void    BLE_SendBytes(const uint8_t *data, uint16_t len); /* 非阻塞环形缓冲发送 (优先 DMA1_Ch7) */

/* 由统一 HAL UART 回调转发调用 */
void    BLE_OnRxEventISR(uint16_t size);
void    BLE_OnTxCpltISR(void);
void    BLE_OnErrorISR(void);

#ifdef __cplusplus
}
#endif

#endif /* __BLE_CH9141_H__ */
