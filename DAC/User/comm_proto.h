#ifndef __COMM_PROTO_H__
#define __COMM_PROTO_H__

#ifdef __cplusplus
extern "C" {
#endif

#include "main.h"

/* 协议与固件版本 */
#define PROTO_VERSION           0x11U   /* v1.1: 支持目标 V/I/风扇查询与用户配置掉电保存 */
#define FW_VERSION              0x11U   /* v1.1 */

/* 帧格式常量（全帧 <= 20 字节，适配 BLE 20B MTU） */
#define PROTO_SOF0              0xAAU
#define PROTO_SOF1              0x55U
#define PROTO_MAX_PAYLOAD       14U
#define PROTO_MAX_FRAME_LEN     (6U + PROTO_MAX_PAYLOAD)

/* 下行命令字 (BLE/PC -> MCU) */
#define CMD_GET_TELEMETRY       0x01U
#define CMD_SET_POWER           0x02U
#define CMD_SET_DAC_RAW         0x03U
#define CMD_SET_VI_TARGET       0x04U
#define CMD_SET_FAN             0x05U
#define CMD_SYS_ACTION          0x06U
#define CMD_SET_STREAM          0x07U
#define CMD_PARAM_GET           0x08U
#define CMD_PARAM_SET           0x09U
#define CMD_CAL_PT_SET          0x0AU   /* 写入 VOUT 多点校准表暂存项: [idx(1), count(1), vout_mv(4), dac_01mv(2), adc_raw(2)] */
#define CMD_CAL_PT_GET          0x0BU   /* 查询 VOUT 多点校准表生效项: [idx(1)] */

/* 上行命令字 (MCU -> BLE/PC) */
#define CMD_RESP_TELEMETRY      0x81U
#define CMD_RESP_ACK            0x82U
#define CMD_RESP_DEVICE_INFO    0x83U
#define CMD_RESP_PARAM          0x84U
#define CMD_RESP_ADC_RAW        0x85U
#define CMD_RESP_CAL_PT         0x86U   /* 回复 VOUT 多点校准表项: [idx(1), count(1), vout_mv(4), dac_01mv(2), adc_raw(2)] */

/* ACK 错误码 */
#define PROTO_ERR_OK            0x00U
#define PROTO_ERR_CRC           0x01U
#define PROTO_ERR_UNKNOWN_CMD   0x02U
#define PROTO_ERR_BAD_PARAM     0x03U
#define PROTO_ERR_FAULT_LOCK    0x04U
#define PROTO_ERR_NOT_STANDBY   0x05U

/* SYS_ACTION 子命令 */
#define SYS_ACT_CLEAR_FAULT     0x01U
#define SYS_ACT_CAL_ZERO        0x02U
#define SYS_ACT_GET_INFO        0x03U
#define SYS_ACT_GET_ADC_RAW     0x04U
#define SYS_ACT_SAVE_CALIB      0x05U   /* 保存 DAC/ADC 校准参数到 Flash (仅待机态允许) */
#define SYS_ACT_RESET_CALIB     0x06U   /* 恢复 DAC 默认校准并保存到 Flash (仅待机态允许) */
#define SYS_ACT_SAVE_USER_CFG   0x07U   /* 保存保护阈值/开机 V-I/风扇配置到 Flash (仅待机态允许) */
#define SYS_ACT_RESET_USER_CFG  0x08U   /* 恢复默认用户配置并保存到 Flash (保留校准表，仅待机态允许) */

/* 参数 ID (PARAM_GET / PARAM_SET) */
#define PARAM_OVP_LIMIT_MV      0x01U
#define PARAM_OCP_LIMIT_MA      0x02U
#define PARAM_OTP_LIMIT_01C     0x03U
#define PARAM_ISENSE_MV_PER_A   0x04U
#define PARAM_VDDA_MV           0x05U
#define PARAM_DAC_CV_GAIN       0x06U   /* DAC_CV 增益系数 x10000 (8500~11500, 默认 10000) */
#define PARAM_DAC_CV_OFFSET     0x07U   /* DAC_CV 零偏 (0.1mV, -2000~+2000, 默认 0) */
#define PARAM_DAC_CC_GAIN       0x08U   /* DAC_CC 增益系数 x10000 (8500~11500, 默认 10000) */
#define PARAM_DAC_CC_OFFSET     0x09U   /* DAC_CC 零偏 (0.1mV, -2000~+2000, 默认 0) */
#define PARAM_TARGET_VOUT_MV    0x0AU   /* 当前目标输出电压 (mV, R/W) */
#define PARAM_TARGET_IOUT_MA    0x0BU   /* 当前目标限流电流 (mA, R/W) */
#define PARAM_FAN_STATE         0x0CU   /* 风扇状态 (RO: bit0..7=duty, bit8=manual) */

/* 默认主动上报周期 (ms) */
#define PROTO_BLE_STREAM_MS     250U    /* 蓝牙默认 4 Hz 主动推送 */
#define PROTO_UART1_STREAM_MS   0U      /* 有线串口默认按需开启 */

void Comm_Init(void);
void Comm_Process(void);

#ifdef __cplusplus
}
#endif

#endif /* __COMM_PROTO_H__ */
