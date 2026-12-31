#include "comm_proto.h"
#include "adc_monitor.h"
#include "ble_ch9141.h"
#include "fan_ctrl.h"
#include "param_store.h"
#include "power_ctrl.h"
#include "pwm_dac.h"
#include "usart.h"

#define UART1_RX_DMA_SIZE       64U
#define UART1_TX_RING_SIZE      128U
#define FRAME_TIMEOUT_MS        100U

typedef enum
{
    COMM_PORT_UART1 = 0,
    COMM_PORT_BLE,
    COMM_PORT_COUNT
} CommPort_t;

typedef enum
{
    PARSE_SOF0 = 0,
    PARSE_SOF1,
    PARSE_LEN,
    PARSE_CMD,
    PARSE_PAYLOAD,
    PARSE_CRC_L,
    PARSE_CRC_H
} ParseState_t;

typedef struct
{
    ParseState_t state;
    uint8_t      len;
    uint8_t      cmd;
    uint8_t      idx;
    uint8_t      payload[PROTO_MAX_PAYLOAD];
    uint16_t     rx_crc;
    uint32_t     last_byte_tick;
    uint16_t     stream_period_ms;
    uint32_t     last_stream_tick;
} PortCtx_t;

/* USART1 DMA 收发缓冲 */
static uint8_t           s_u1_rx_dma_buf[UART1_RX_DMA_SIZE];
static volatile uint16_t s_u1_rx_wr_pos = 0U;
static uint16_t          s_u1_rx_rd_pos = 0U;

static uint8_t           s_u1_tx_ring[UART1_TX_RING_SIZE];
static volatile uint16_t s_u1_tx_head = 0U;
static volatile uint16_t s_u1_tx_tail = 0U;
static volatile uint16_t s_u1_tx_dma_len = 0U;

static PortCtx_t         s_port[COMM_PORT_COUNT];

/* ======================== 基础工具函数 ======================== */

/**
 * @brief  保存 PRIMASK 并关闭全局中断（极短临界区保护）
 */
static uint32_t irq_save_disable(void)
{
    uint32_t primask = __get_PRIMASK();
    __disable_irq();
    return primask;
}

/**
 * @brief  按先前保存的 PRIMASK 恢复中断状态
 */
static void irq_restore(uint32_t primask)
{
    if (primask == 0U)
    {
        __enable_irq();
    }
}

/**
 * @brief  计算 Modbus CRC16 校验值（多项式 0xA001，初值 0xFFFF）
 */
static uint16_t crc16_modbus(const uint8_t *data, uint16_t len)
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
 * @brief  按小端序 (Little-Endian) 从字节流读取 uint16_t
 */
static uint16_t rd_u16_le(const uint8_t *p)
{
    return (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8U));
}

/**
 * @brief  按小端序 (Little-Endian) 从字节流读取 int32_t
 */
static int32_t rd_i32_le(const uint8_t *p)
{
    uint32_t v = (uint32_t)p[0]
               | ((uint32_t)p[1] << 8U)
               | ((uint32_t)p[2] << 16U)
               | ((uint32_t)p[3] << 24U);
    return (int32_t)v;
}

/**
 * @brief  按小端序 (Little-Endian) 将 uint16_t 写入字节流
 */
static void wr_u16_le(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xFFU);
    p[1] = (uint8_t)((v >> 8U) & 0xFFU);
}

/**
 * @brief  按小端序 (Little-Endian) 将 int32_t 写入字节流
 */
static void wr_i32_le(uint8_t *p, int32_t v)
{
    uint32_t u = (uint32_t)v;
    p[0] = (uint8_t)(u & 0xFFU);
    p[1] = (uint8_t)((u >> 8U) & 0xFFU);
    p[2] = (uint8_t)((u >> 16U) & 0xFFU);
    p[3] = (uint8_t)((u >> 24U) & 0xFFU);
}

/* ======================== USART1 DMA 非阻塞发送 ======================== */

/**
 * @brief  从 USART1 发送环形缓冲取出一块连续数据并启动 DMA1_Ch4 非阻塞发送
 */
static void uart1_tx_kick(void)
{
    uint16_t tail;
    uint16_t head;
    uint16_t chunk;
    uint32_t primask = irq_save_disable();

    if (s_u1_tx_dma_len != 0U || s_u1_tx_head == s_u1_tx_tail)
    {
        irq_restore(primask);
        return;
    }

    /* 取从 tail 到 head（或数组末尾）的最大连续块长，发完再由 TxCplt 续发剩余 */
    tail = s_u1_tx_tail;
    head = s_u1_tx_head;
    chunk = (head > tail) ? (head - tail) : (UART1_TX_RING_SIZE - tail);
    s_u1_tx_dma_len = chunk;
    irq_restore(primask);

    if (HAL_UART_Transmit_DMA(&huart1, &s_u1_tx_ring[tail], chunk) != HAL_OK)
    {
        primask = irq_save_disable();
        s_u1_tx_dma_len = 0U;
        irq_restore(primask);
    }
}

/**
 * @brief  将待发数据写入 USART1 发送环形队列并触发 DMA 发送（满时丢弃不阻塞）
 */
static void uart1_send_bytes(const uint8_t *data, uint16_t len)
{
    uint32_t primask = irq_save_disable();
    for (uint16_t i = 0U; i < len; i++)
    {
        uint16_t next = (uint16_t)((s_u1_tx_head + 1U) % UART1_TX_RING_SIZE);
        if (next == s_u1_tx_tail)
        {
            break;
        }
        s_u1_tx_ring[s_u1_tx_head] = data[i];
        s_u1_tx_head = next;
    }
    irq_restore(primask);

    uart1_tx_kick();
}

/**
 * @brief  封装二进制协议帧 (AA 55 LEN CMD PAYLOAD CRC16_LE) 并按端口路由发送
 * @param  port    目标通道 (COMM_PORT_UART1 / COMM_PORT_BLE)
 * @param  cmd     命令字
 * @param  payload 载荷首地址
 * @param  len     载荷长度 (0 ~ PROTO_MAX_PAYLOAD)
 */
static void send_frame(CommPort_t port, uint8_t cmd, const uint8_t *payload, uint8_t len)
{
    if (len > PROTO_MAX_PAYLOAD)
    {
        return;
    }

    uint8_t buf[PROTO_MAX_FRAME_LEN];
    buf[0] = PROTO_SOF0;
    buf[1] = PROTO_SOF1;
    buf[2] = len;
    buf[3] = cmd;

    for (uint8_t i = 0U; i < len; i++)
    {
        buf[4U + i] = payload[i];
    }

    /* CRC16 覆盖 LEN + CMD + PAYLOAD */
    uint16_t crc = crc16_modbus(&buf[2], (uint16_t)(2U + len));
    wr_u16_le(&buf[4U + len], crc);

    uint16_t total = (uint16_t)(6U + len);
    if (port == COMM_PORT_BLE)
    {
        BLE_SendBytes(buf, total);
    }
    else
    {
        uart1_send_bytes(buf, total);
    }
}

/* ======================== 上行帧构造 ======================== */

/**
 * @brief  发送通用应答帧 (0x80 ACK)：回传原命令字与错误码
 */
static void send_ack(CommPort_t port, uint8_t req_cmd, uint8_t err)
{
    uint8_t p[2] = {req_cmd, err};
    send_frame(port, CMD_RESP_ACK, p, 2U);
}

/**
 * @brief  打包并发送实时遥测帧 (0x81，14 字节载荷：VOUT/IOUT/DAC/双路温度/状态标志/风扇)
 */
static void send_telemetry(CommPort_t port)
{
    uint8_t p[14];
    const AdcMeasure_t *m = ADC_Monitor_GetData();

    /* 电压/电流按协议缩放为 10mV / 10mA 单位四舍五入打包 */
    uint16_t vout_10mv = (uint16_t)((m->vout_mv + 5U) / 10U);
    uint16_t iout_10ma = (uint16_t)((m->iout_ma + 5U) / 10U);
    uint8_t  flags = (uint8_t)((uint8_t)Power_GetState() & 0x03U);
    uint8_t  flt = Power_GetFaultFlags();

    if ((flt & POWER_FAULT_OVP) != 0U) flags |= 0x04U;
    if ((flt & POWER_FAULT_OCP) != 0U) flags |= 0x08U;
    if ((flt & POWER_FAULT_OTP) != 0U) flags |= 0x10U;
    if (Fan_GetMode() == FAN_MODE_MANUAL) flags |= 0x20U;
    if (Power_IsCcMode() != 0U) flags |= 0x40U;

    wr_u16_le(&p[0], vout_10mv);
    wr_u16_le(&p[2], iout_10ma);
    wr_u16_le(&p[4], PWM_DAC_GetVoltage01Mv(PWM_DAC_CH_CV));
    wr_u16_le(&p[6], PWM_DAC_GetVoltage01Mv(PWM_DAC_CH_CC));
    wr_u16_le(&p[8], (uint16_t)m->temp_a_01c);
    wr_u16_le(&p[10], (uint16_t)m->temp_b_01c);
    p[12] = flags;
    p[13] = Fan_GetDutyPct();

    send_frame(port, CMD_RESP_TELEMETRY, p, 14U);
}

/**
 * @brief  打包并发送设备信息与诊断帧 (0x83：协议/固件版本、量程、DAC 回采、电流零偏)
 */
static void send_device_info(CommPort_t port)
{
    uint8_t p[14];
    const AdcMeasure_t *m = ADC_Monitor_GetData();

    p[0] = PROTO_VERSION;
    p[1] = FW_VERSION;
    wr_u16_le(&p[2], (uint16_t)((POWER_VOUT_MIN_MV + 5U) / 10U));
    wr_u16_le(&p[4], (uint16_t)((POWER_VOUT_MAX_MV + 5U) / 10U));
    wr_u16_le(&p[6], (uint16_t)((Power_GetMaxIoutMa() + 5U) / 10U));
    wr_u16_le(&p[8], m->dac_cv_mv);
    wr_u16_le(&p[10], m->dac_cc_mv);
    wr_u16_le(&p[12], m->isense_zero_raw);

    send_frame(port, CMD_RESP_DEVICE_INFO, p, 14U);
}

/**
 * @brief  发送参数查询应答帧 (0x82)：回传参数 ID 及 32 位有符号当前值
 */
static void send_param_resp(CommPort_t port, uint8_t param_id, int32_t value)
{
    uint8_t p[5];
    p[0] = param_id;
    wr_i32_le(&p[1], value);
    send_frame(port, CMD_RESP_PARAM, p, 5U);
}

/**
 * @brief  发送 6 路 12-bit 滤波后 ADC 原始值帧 (0x85，12 字节载荷)
 */
static void send_adc_raw(CommPort_t port)
{
    uint8_t p[ADC_CH_COUNT * 2U];
    const AdcMeasure_t *m = ADC_Monitor_GetData();

    for (uint8_t i = 0U; i < ADC_CH_COUNT; i++)
    {
        wr_u16_le(&p[i * 2U], m->raw[i]);
    }
    send_frame(port, CMD_RESP_ADC_RAW, p, (uint8_t)(ADC_CH_COUNT * 2U));
}

/**
 * @brief  发送 VOUT 多点分段校准表项应答帧 (0x86，10 字节载荷：含 ADC_CH_VOUT 原始值)
 */
static void send_cal_point(CommPort_t port, uint8_t idx, uint8_t count, uint32_t vout_mv, uint16_t dac_01mv, uint16_t adc_raw)
{
    uint8_t p[10];
    p[0] = idx;
    p[1] = count;
    wr_i32_le(&p[2], (int32_t)vout_mv);
    wr_u16_le(&p[6], dac_01mv);
    wr_u16_le(&p[8], adc_raw);
    send_frame(port, CMD_RESP_CAL_PT, p, 10U);
}

/* ======================== 下行命令分发 ======================== */

/**
 * @brief  解析并执行已通过 CRC16 校验的下行协议帧，并按命令规范回复 ACK 或数据帧
 */
static void handle_frame(CommPort_t port, uint8_t cmd, const uint8_t *p, uint8_t len)
{
    switch (cmd)
    {
        case CMD_GET_TELEMETRY:
            if (len != 0U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            send_telemetry(port);
            send_adc_raw(port);
            break;

        case CMD_SET_POWER:
            if (len != 1U || p[0] > 1U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            if (p[0] != 0U)
            {
                if (Power_Enable() == 0U)
                {
                    send_ack(port, cmd, PROTO_ERR_FAULT_LOCK);
                    return;
                }
            }
            else
            {
                Power_Disable();
            }
            send_ack(port, cmd, PROTO_ERR_OK);
            send_telemetry(port);
            break;

        case CMD_SET_DAC_RAW:
            if (len != 4U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            {
                uint16_t cv = rd_u16_le(&p[0]);
                uint16_t cc = rd_u16_le(&p[2]);
                if (cv != 0xFFFFU) PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CV, cv);
                if (cc != 0xFFFFU) PWM_DAC_SetVoltage01Mv(PWM_DAC_CH_CC, cc);
            }
            send_ack(port, cmd, PROTO_ERR_OK);
            send_telemetry(port);
            break;

        case CMD_SET_VI_TARGET:
            if (len != 4U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            {
                uint16_t v_10mv = rd_u16_le(&p[0]);
                uint16_t i_10ma = rd_u16_le(&p[2]);
                if (v_10mv != 0xFFFFU) Power_SetTargetVoutMv((uint32_t)v_10mv * 10U);
                if (i_10ma != 0xFFFFU) Power_SetTargetIoutMa((uint32_t)i_10ma * 10U);
            }
            send_ack(port, cmd, PROTO_ERR_OK);
            send_telemetry(port);
            break;

        case CMD_SET_FAN:
            if (len != 2U || p[0] > 1U || p[1] > 100U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            if (p[0] == 0U)
            {
                Fan_SetAuto();
            }
            else
            {
                Fan_SetManualDuty(p[1]);
            }
            send_ack(port, cmd, PROTO_ERR_OK);
            send_telemetry(port);
            break;

        case CMD_SYS_ACTION:
            if (len != 1U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            if (p[0] == SYS_ACT_CLEAR_FAULT)
            {
                Power_ClearFault();
                send_ack(port, cmd, PROTO_ERR_OK);
                send_telemetry(port);
            }
            else if (p[0] == SYS_ACT_CAL_ZERO)
            {
                ADC_Monitor_CalibrateCurrentZero();
                send_ack(port, cmd, PROTO_ERR_OK);
                send_telemetry(port);
            }
            else if (p[0] == SYS_ACT_GET_INFO)
            {
                send_device_info(port);
            }
            else if (p[0] == SYS_ACT_GET_ADC_RAW)
            {
                send_adc_raw(port);
            }
            else if (p[0] == SYS_ACT_SAVE_CALIB)
            {
                if (Power_GetState() != POWER_STATE_STANDBY)
                {
                    send_ack(port, cmd, PROTO_ERR_NOT_STANDBY);
                }
                else
                {
                    uint8_t ok = ParamStore_Save();
                    send_ack(port, cmd, (ok != 0U) ? PROTO_ERR_OK : PROTO_ERR_BAD_PARAM);
                }
            }
            else if (p[0] == SYS_ACT_RESET_CALIB)
            {
                if (Power_GetState() != POWER_STATE_STANDBY)
                {
                    send_ack(port, cmd, PROTO_ERR_NOT_STANDBY);
                }
                else
                {
                    uint8_t ok = ParamStore_ResetCalib();
                    send_ack(port, cmd, (ok != 0U) ? PROTO_ERR_OK : PROTO_ERR_BAD_PARAM);
                    send_telemetry(port);
                }
            }
            else if (p[0] == SYS_ACT_SAVE_USER_CFG)
            {
                if (Power_GetState() != POWER_STATE_STANDBY)
                {
                    send_ack(port, cmd, PROTO_ERR_NOT_STANDBY);
                }
                else
                {
                    uint8_t ok = ParamStore_SaveUserCfg();
                    send_ack(port, cmd, (ok != 0U) ? PROTO_ERR_OK : PROTO_ERR_BAD_PARAM);
                }
            }
            else if (p[0] == SYS_ACT_RESET_USER_CFG)
            {
                if (Power_GetState() != POWER_STATE_STANDBY)
                {
                    send_ack(port, cmd, PROTO_ERR_NOT_STANDBY);
                }
                else
                {
                    uint8_t ok = ParamStore_ResetUserCfg();
                    send_ack(port, cmd, (ok != 0U) ? PROTO_ERR_OK : PROTO_ERR_BAD_PARAM);
                    send_telemetry(port);
                }
            }
            else
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
            }
            break;

        case CMD_SET_STREAM:
            if (len != 2U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            {
                uint16_t ms = rd_u16_le(&p[0]);
                if (ms != 0U && (ms < 100U || ms > 5000U))
                {
                    send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                    return;
                }
                s_port[port].stream_period_ms = ms;
                s_port[port].last_stream_tick = HAL_GetTick();
            }
            send_ack(port, cmd, PROTO_ERR_OK);
            break;

        case CMD_PARAM_GET:
            if (len != 1U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            switch (p[0])
            {
                case PARAM_OVP_LIMIT_MV:    send_param_resp(port, p[0], (int32_t)Power_GetOvpLimitMv()); break;
                case PARAM_OCP_LIMIT_MA:    send_param_resp(port, p[0], (int32_t)Power_GetOcpLimitMa()); break;
                case PARAM_OTP_LIMIT_01C:   send_param_resp(port, p[0], (int32_t)Power_GetOtpLimit01C()); break;
                case PARAM_ISENSE_MV_PER_A: send_param_resp(port, p[0], (int32_t)ADC_Monitor_GetIsenseMvPerA()); break;
                case PARAM_VDDA_MV:         send_param_resp(port, p[0], (int32_t)ADC_Monitor_GetVddaMv()); break;
                case PARAM_DAC_CV_GAIN:     send_param_resp(port, p[0], (int32_t)PWM_DAC_GetGainX10000(PWM_DAC_CH_CV)); break;
                case PARAM_DAC_CV_OFFSET:   send_param_resp(port, p[0], (int32_t)PWM_DAC_GetOffset01Mv(PWM_DAC_CH_CV)); break;
                case PARAM_DAC_CC_GAIN:     send_param_resp(port, p[0], (int32_t)PWM_DAC_GetGainX10000(PWM_DAC_CH_CC)); break;
                case PARAM_DAC_CC_OFFSET:   send_param_resp(port, p[0], (int32_t)PWM_DAC_GetOffset01Mv(PWM_DAC_CH_CC)); break;
                case PARAM_TARGET_VOUT_MV:  send_param_resp(port, p[0], (int32_t)Power_GetTargetVoutMv()); break;
                case PARAM_TARGET_IOUT_MA:  send_param_resp(port, p[0], (int32_t)Power_GetTargetIoutMa()); break;
                case PARAM_FAN_STATE:
                    {
                        int32_t packed = (int32_t)(Fan_GetDutyPct() & 0xFFU) |
                                         ((Fan_GetMode() == FAN_MODE_MANUAL) ? 0x100 : 0);
                        send_param_resp(port, p[0], packed);
                    }
                    break;
                default:                    send_ack(port, cmd, PROTO_ERR_BAD_PARAM); break;
            }
            break;

        case CMD_PARAM_SET:
            if (len != 5U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            {
                int32_t val = rd_i32_le(&p[1]);
                uint8_t ok = 0U;
                switch (p[0])
                {
                    case PARAM_OVP_LIMIT_MV:    if (val >= 0) ok = Power_SetOvpLimitMv((uint32_t)val); break;
                    case PARAM_OCP_LIMIT_MA:    if (val >= 0) ok = Power_SetOcpLimitMa((uint32_t)val); break;
                    case PARAM_OTP_LIMIT_01C:   ok = Power_SetOtpLimit01C((int16_t)val); break;
                    case PARAM_ISENSE_MV_PER_A: if (val >= 0) ok = ADC_Monitor_SetIsenseMvPerA((uint16_t)val); break;
                    case PARAM_VDDA_MV:         if (val >= 0) ok = ADC_Monitor_SetVddaMv((uint16_t)val); break;
                    case PARAM_DAC_CV_GAIN:     if (val >= 0 && val <= 65535) ok = PWM_DAC_SetGainX10000(PWM_DAC_CH_CV, (uint16_t)val); break;
                    case PARAM_DAC_CV_OFFSET:   if (val >= -32768 && val <= 32767) ok = PWM_DAC_SetOffset01Mv(PWM_DAC_CH_CV, (int16_t)val); break;
                    case PARAM_DAC_CC_GAIN:     if (val >= 0 && val <= 65535) ok = PWM_DAC_SetGainX10000(PWM_DAC_CH_CC, (uint16_t)val); break;
                    case PARAM_DAC_CC_OFFSET:   if (val >= -32768 && val <= 32767) ok = PWM_DAC_SetOffset01Mv(PWM_DAC_CH_CC, (int16_t)val); break;
                    case PARAM_TARGET_VOUT_MV:
                        if (val >= (int32_t)POWER_VOUT_MIN_MV && val <= (int32_t)POWER_VOUT_MAX_MV)
                        {
                            Power_SetTargetVoutMv((uint32_t)val);
                            ok = 1U;
                        }
                        break;
                    case PARAM_TARGET_IOUT_MA:
                        if (val >= 0 && val <= 50000)
                        {
                            Power_SetTargetIoutMa((uint32_t)val);
                            ok = 1U;
                        }
                        break;
                    default:                    ok = 0U; break;
                }
                send_ack(port, cmd, (ok != 0U) ? PROTO_ERR_OK : PROTO_ERR_BAD_PARAM);
            }
            break;

        case CMD_CAL_PT_SET:
            if (len != 8U && len != 10U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            {
                uint8_t  idx = p[0];
                uint8_t  cnt = p[1];
                uint32_t vout_mv = (uint32_t)rd_i32_le(&p[2]);
                uint16_t dac_01mv = rd_u16_le(&p[6]);
                uint16_t adc_raw = (len == 10U) ? rd_u16_le(&p[8]) : 0U;
                uint8_t  ok = Power_VoutCal_StagePoint(idx, cnt, vout_mv, dac_01mv, adc_raw);
                send_ack(port, cmd, (ok != 0U) ? PROTO_ERR_OK : PROTO_ERR_BAD_PARAM);
            }
            break;

        case CMD_CAL_PT_GET:
            if (len != 1U)
            {
                send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                return;
            }
            {
                uint8_t idx = p[0];
                uint8_t cnt = Power_VoutCal_GetCount();
                if (cnt == 0U)
                {
                    send_cal_point(port, 0U, 0U, 0U, 0U, 0U);
                }
                else if (idx < cnt)
                {
                    PowerVoutCalPoint_t pt;
                    if (Power_VoutCal_GetPoint(idx, &pt) != 0U)
                    {
                        send_cal_point(port, idx, cnt, pt.vout_mv, pt.dac_01mv, pt.adc_raw);
                    }
                    else
                    {
                        send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                    }
                }
                else
                {
                    send_ack(port, cmd, PROTO_ERR_BAD_PARAM);
                }
            }
            break;

        default:
            send_ack(port, cmd, PROTO_ERR_UNKNOWN_CMD);
            break;
    }
}

/* ======================== 字节流帧解析状态机 ======================== */

/**
 * @brief  逐字节驱动指定端口的协议帧解析状态机（支持帧间超时自动复位与 CRC16 校验）
 * @param  port 来源端口 (UART1 / BLE)
 * @param  b    新收到的 1 字节
 * @param  now  当前毫秒时间戳
 */
static void parse_byte(CommPort_t port, uint8_t b, uint32_t now)
{
    PortCtx_t *ctx = &s_port[port];

    /* 帧内字节间隔超时则丢弃半截残帧，防止状态机永久卡死 */
    if (ctx->state != PARSE_SOF0 && (now - ctx->last_byte_tick) > FRAME_TIMEOUT_MS)
    {
        ctx->state = PARSE_SOF0;
    }
    ctx->last_byte_tick = now;

    switch (ctx->state)
    {
        case PARSE_SOF0:
            if (b == PROTO_SOF0) ctx->state = PARSE_SOF1;
            break;

        case PARSE_SOF1:
            if (b == PROTO_SOF1)
            {
                ctx->state = PARSE_LEN;
            }
            else if (b != PROTO_SOF0)
            {
                ctx->state = PARSE_SOF0;
            }
            break;

        case PARSE_LEN:
            if (b <= PROTO_MAX_PAYLOAD)
            {
                ctx->len = b;
                ctx->idx = 0U;
                ctx->state = PARSE_CMD;
            }
            else
            {
                ctx->state = PARSE_SOF0;
            }
            break;

        case PARSE_CMD:
            ctx->cmd = b;
            ctx->state = (ctx->len > 0U) ? PARSE_PAYLOAD : PARSE_CRC_L;
            break;

        case PARSE_PAYLOAD:
            ctx->payload[ctx->idx++] = b;
            if (ctx->idx >= ctx->len)
            {
                ctx->state = PARSE_CRC_L;
            }
            break;

        case PARSE_CRC_L:
            ctx->rx_crc = (uint16_t)b;
            ctx->state = PARSE_CRC_H;
            break;

        case PARSE_CRC_H:
        {
            ctx->rx_crc |= (uint16_t)((uint16_t)b << 8U);
            ctx->state = PARSE_SOF0;

            uint8_t crc_buf[2U + PROTO_MAX_PAYLOAD];
            crc_buf[0] = ctx->len;
            crc_buf[1] = ctx->cmd;
            for (uint8_t i = 0U; i < ctx->len; i++)
            {
                crc_buf[2U + i] = ctx->payload[i];
            }

            if (crc16_modbus(crc_buf, (uint16_t)(2U + ctx->len)) == ctx->rx_crc)
            {
                handle_frame(port, ctx->cmd, ctx->payload, ctx->len);
            }
            else
            {
                send_ack(port, ctx->cmd, PROTO_ERR_CRC);
            }
            break;
        }

        default:
            ctx->state = PARSE_SOF0;
            break;
    }
}

/* ======================== 初始化与主循环 ======================== */

/**
 * @brief  初始化双通道通信协议栈并启动 USART1 循环 DMA + IDLE 接收
 */
void Comm_Init(void)
{
    uint32_t now = HAL_GetTick();

    for (uint8_t i = 0U; i < COMM_PORT_COUNT; i++)
    {
        s_port[i].state = PARSE_SOF0;
        s_port[i].last_byte_tick = now;
        s_port[i].last_stream_tick = now;
    }
    s_port[COMM_PORT_UART1].stream_period_ms = PROTO_UART1_STREAM_MS;
    s_port[COMM_PORT_BLE].stream_period_ms = PROTO_BLE_STREAM_MS;

    /* 等待串口 TX 空闲电平稳定并清掉上电毛刺，再启动 USART1 DMA 循环接收 + IDLE */
    HAL_Delay(20);
    __HAL_UART_CLEAR_OREFLAG(&huart1);
    __HAL_UART_FLUSH_DRREGISTER(&huart1);
    s_u1_rx_wr_pos = 0U;
    s_u1_rx_rd_pos = 0U;
    s_u1_tx_head = 0U;
    s_u1_tx_tail = 0U;
    s_u1_tx_dma_len = 0U;

    HAL_UARTEx_ReceiveToIdle_DMA(&huart1, s_u1_rx_dma_buf, UART1_RX_DMA_SIZE);
}

/**
 * @brief  通信协议主循环调度任务（非阻塞）：排空双路接收缓冲、解析命令并定时推送遥测
 */
void Comm_Process(void)
{
    uint32_t now = HAL_GetTick();

    /* 1. 处理 USART1 DMA 接收缓冲 */
    uint16_t wr = s_u1_rx_wr_pos;
    while (s_u1_rx_rd_pos != wr)
    {
        uint8_t b = s_u1_rx_dma_buf[s_u1_rx_rd_pos];
        s_u1_rx_rd_pos = (uint16_t)((s_u1_rx_rd_pos + 1U) % UART1_RX_DMA_SIZE);
        parse_byte(COMM_PORT_UART1, b, now);
    }

    /* 2. 处理 USART2 (BLE) DMA 循环接收缓冲 */
    uint8_t ble_b = 0U;
    while (BLE_ReadByte(&ble_b) != 0U)
    {
        parse_byte(COMM_PORT_BLE, ble_b, now);
    }

    /* 3. 双通道独立主动遥测推送 */
    for (uint8_t p = 0U; p < COMM_PORT_COUNT; p++)
    {
        uint16_t period = s_port[p].stream_period_ms;
        if (period > 0U && (now - s_port[p].last_stream_tick) >= period)
        {
            s_port[p].last_stream_tick = now;
            send_telemetry((CommPort_t)p);
            send_adc_raw((CommPort_t)p);
        }
    }
}

/* ======================== HAL UART 统一回调分发 ======================== */

/**
 * @brief  HAL UART 空闲/半满/全满接收回调：分别更新 USART1 与 USART2(BLE) DMA 写指针
 */
void HAL_UARTEx_RxEventCallback(UART_HandleTypeDef *huart, uint16_t Size)
{
    if (huart->Instance == USART1)
    {
        s_u1_rx_wr_pos = (uint16_t)(Size % UART1_RX_DMA_SIZE);
    }
    else if (huart->Instance == USART2)
    {
        BLE_OnRxEventISR(Size);
    }
}

/**
 * @brief  HAL UART DMA 发送完成回调：推进发送环形队列尾指针并续发下一段
 */
void HAL_UART_TxCpltCallback(UART_HandleTypeDef *huart)
{
    if (huart->Instance == USART1)
    {
        s_u1_tx_tail = (uint16_t)((s_u1_tx_tail + s_u1_tx_dma_len) % UART1_TX_RING_SIZE);
        s_u1_tx_dma_len = 0U;
        uart1_tx_kick();
    }
    else if (huart->Instance == USART2)
    {
        BLE_OnTxCpltISR();
    }
}

/**
 * @brief  HAL UART 错误回调：清除溢出标志并自动重启对应端口的循环 DMA 接收
 */
void HAL_UART_ErrorCallback(UART_HandleTypeDef *huart)
{
    if (huart->Instance == USART1)
    {
        __HAL_UART_CLEAR_OREFLAG(huart);
        s_u1_rx_wr_pos = 0U;
        s_u1_rx_rd_pos = 0U;
        HAL_UARTEx_ReceiveToIdle_DMA(&huart1, s_u1_rx_dma_buf, UART1_RX_DMA_SIZE);
    }
    else if (huart->Instance == USART2)
    {
        BLE_OnErrorISR();
    }
}
