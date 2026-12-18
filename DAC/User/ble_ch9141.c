#include "ble_ch9141.h"
#include "usart.h"
#include <string.h>

#define BLE_RX_DMA_SIZE     256U
#define BLE_TX_RING_SIZE    128U
#define BLE_AT_RESP_MAX     48U

static uint8_t           s_rx_dma_buf[BLE_RX_DMA_SIZE];
static volatile uint16_t s_rx_wr_pos = 0U;
static volatile uint16_t s_rx_rd_pos = 0U;
static volatile uint8_t  s_rx_rearm_pending = 0U;

static uint8_t           s_tx_ring[BLE_TX_RING_SIZE];
static volatile uint16_t s_tx_head = 0U;
static volatile uint16_t s_tx_tail = 0U;
static volatile uint16_t s_tx_busy_len = 0U;

/**
 * @brief  保存当前 PRIMASK 状态并关闭全局中断（用于极短临界区保护）
 */
static uint32_t irq_save_disable(void)
{
    uint32_t primask = __get_PRIMASK();
    __disable_irq();
    return primask;
}

/**
 * @brief  按先前保存的 PRIMASK 状态恢复中断使能
 */
static void irq_restore(uint32_t primask)
{
    if (primask == 0U)
    {
        __enable_irq();
    }
}

/**
 * @brief  尝试从 BLE 发送环形缓冲取出一段连续字节并启动 USART2_TX DMA (DMA1_Ch7)
 * @note   支持主循环与 TxCplt 中断调用；若当前 DMA 忙或队列空则直接返回
 */
static void ble_tx_kick(void)
{
    uint16_t tail;
    uint16_t head;
    uint16_t chunk;
    uint32_t primask = irq_save_disable();

    if (s_tx_busy_len != 0U || s_tx_head == s_tx_tail)
    {
        irq_restore(primask);
        return;
    }

    /* 计算从 tail 到 head（或数组末尾）的最大连续可发送块长，避免跨界拷贝 */
    tail = s_tx_tail;
    head = s_tx_head;
    chunk = (head > tail) ? (head - tail) : (BLE_TX_RING_SIZE - tail);
    s_tx_busy_len = chunk;

    /* 临界区内启动 DMA/IT 发送，避免期间被 USART2 RX 中断抢占导致 huart2.Lock 冲突 (HAL_BUSY) */
    HAL_StatusTypeDef st = (huart2.hdmatx != NULL)
                               ? HAL_UART_Transmit_DMA(&huart2, &s_tx_ring[tail], chunk)
                               : HAL_UART_Transmit_IT(&huart2, &s_tx_ring[tail], chunk);
    if (st != HAL_OK)
    {
        s_tx_busy_len = 0U;
    }
    irq_restore(primask);
}

/**
 * @brief  控制 CH9141K 蓝牙模块 AT 配置引脚电平
 * @param  enable_at 1: 拉低进入 AT 配置模式; 0: 拉高退出并进入透传模式
 */
void BLE_SetAtMode(uint8_t enable_at)
{
    /* CH9141K: AT 引脚低电平进入 AT 配置模式，高电平为正常透传模式 */
    HAL_GPIO_WritePin(BLE_AT_GPIO_Port,
                      BLE_AT_Pin,
                      (enable_at != 0U) ? GPIO_PIN_RESET : GPIO_PIN_SET);
}

/* 开机一次性 AT 交互辅助：发指令并按短超时收回复，返回收到的字节数 */
static uint16_t ble_at_exchange(const char *cmd, char *resp, uint16_t resp_size, uint32_t timeout_ms)
{
    uint16_t cmd_len = (uint16_t)strlen(cmd);
    uint16_t rx_len = 0U;
    uint32_t start = HAL_GetTick();

    __HAL_UART_CLEAR_OREFLAG(&huart2);
    __HAL_UART_FLUSH_DRREGISTER(&huart2);

    (void)HAL_UART_Transmit(&huart2, (uint8_t *)cmd, cmd_len, 30U);

    while ((HAL_GetTick() - start) < timeout_ms && rx_len < (resp_size - 1U))
    {
        uint8_t b = 0U;
        if (HAL_UART_Receive(&huart2, &b, 1U, 10U) == HAL_OK)
        {
            resp[rx_len++] = (char)b;
            /* 收到换行且已有内容时适当提前结束等待 */
            if (b == '\n' && rx_len >= 4U)
            {
                break;
            }
        }
    }
    resp[rx_len] = '\0';
    return rx_len;
}

/* 上电检查 CH9141K 蓝牙名称，仅在名称不匹配时写入并重启（避免每次上电重复擦写内部 Flash） */
static void ble_ensure_device_name(void)
{
    char resp[BLE_AT_RESP_MAX];

    /* 拉低 BLE_AT 进入 AT 配置模式，等待模块响应 */
    BLE_SetAtMode(1U);
    HAL_Delay(30U);

    uint16_t n = ble_at_exchange("AT+NAME?\r\n", resp, sizeof(resp), 120U);
    if (n > 0U && strstr(resp, BLE_DEVICE_NAME) == NULL)
    {
        (void)ble_at_exchange("AT+NAME=" BLE_DEVICE_NAME "\r\n", resp, sizeof(resp), 150U);
        (void)ble_at_exchange("AT+RESET\r\n", resp, sizeof(resp), 100U);
        BLE_SetAtMode(0U);
        HAL_Delay(150U);
    }
    else
    {
        BLE_SetAtMode(0U);
        HAL_Delay(20U);
    }
}

/**
 * @brief  重置接收指针并启动 USART2_RX 循环 DMA + IDLE 空闲中断接收 (DMA1_Ch6)
 */
static void ble_rx_arm_dma(void)
{
    s_rx_wr_pos = 0U;
    s_rx_rd_pos = 0U;
    if (HAL_UARTEx_ReceiveToIdle_DMA(&huart2, s_rx_dma_buf, BLE_RX_DMA_SIZE) == HAL_OK)
    {
        s_rx_rearm_pending = 0U;
    }
    else
    {
        s_rx_rearm_pending = 1U;
    }
}

/**
 * @brief  初始化 BLE 透传模块：先校对蓝牙广播名称，再开启 USART2 循环 DMA 接收
 */
void BLE_Init(void)
{
    s_rx_wr_pos = 0U;
    s_rx_rd_pos = 0U;
    s_rx_rearm_pending = 0U;
    s_tx_head = 0U;
    s_tx_tail = 0U;
    s_tx_busy_len = 0U;

    /* 启动 DMA 循环接收前完成一次性名称校验/设置 */
    ble_ensure_device_name();

    __HAL_UART_CLEAR_OREFLAG(&huart2);
    __HAL_UART_FLUSH_DRREGISTER(&huart2);
    ble_rx_arm_dma();
}

/**
 * @brief  非阻塞从 BLE 接收循环 DMA 缓冲读取 1 字节（带接收通道掉线自愈检查）
 * @param  out_byte 输出字节指针
 * @return 1: 成功读出 1 字节; 0: 缓冲区空
 */
uint8_t BLE_ReadByte(uint8_t *out_byte)
{
    /* 自愈检查：若因异常或 HAL_BUSY 导致 RX DMA 停止，立即在主循环重新挂起接收 */
    if (s_rx_rearm_pending != 0U || huart2.RxState == HAL_UART_STATE_READY)
    {
        uint32_t primask = irq_save_disable();
        if (huart2.RxState == HAL_UART_STATE_READY)
        {
            __HAL_UART_CLEAR_OREFLAG(&huart2);
            ble_rx_arm_dma();
        }
        else
        {
            s_rx_rearm_pending = 0U;
        }
        irq_restore(primask);
    }

    uint16_t wr = s_rx_wr_pos;
    if (out_byte == NULL || s_rx_rd_pos == wr)
    {
        return 0U;
    }

    *out_byte = s_rx_dma_buf[s_rx_rd_pos];
    s_rx_rd_pos = (uint16_t)((s_rx_rd_pos + 1U) % BLE_RX_DMA_SIZE);
    return 1U;
}

/**
 * @brief  将待发送数据压入 BLE 环形队列并触发非阻塞 DMA 发送
 * @param  data 待发送字节数组
 * @param  len  字节长度
 */
void BLE_SendBytes(const uint8_t *data, uint16_t len)
{
    if (data == NULL || len == 0U)
    {
        return;
    }

    uint32_t primask = irq_save_disable();
    for (uint16_t i = 0U; i < len; i++)
    {
        uint16_t next = (uint16_t)((s_tx_head + 1U) % BLE_TX_RING_SIZE);
        if (next == s_tx_tail)
        {
            /* 环形缓冲满则丢弃后续字节，绝不阻塞主循环 */
            break;
        }
        s_tx_ring[s_tx_head] = data[i];
        s_tx_head = next;
    }
    irq_restore(primask);

    ble_tx_kick();
}

/**
 * @brief  USART2 IDLE/HT/TC 接收事件中断回调：仅更新 DMA 写指针
 * @param  size HAL 报告的当前已接收累计位置
 */
void BLE_OnRxEventISR(uint16_t size)
{
    s_rx_wr_pos = (uint16_t)(size % BLE_RX_DMA_SIZE);
}

/**
 * @brief  USART2_TX DMA 发送完成中断回调：推进尾指针并链式续发剩余队列
 */
void BLE_OnTxCpltISR(void)
{
    s_tx_tail = (uint16_t)((s_tx_tail + s_tx_busy_len) % BLE_TX_RING_SIZE);
    s_tx_busy_len = 0U;
    ble_tx_kick();
}

/**
 * @brief  USART2 错误中断回调：清除溢出标志并重启循环 DMA 接收
 */
void BLE_OnErrorISR(void)
{
    __HAL_UART_CLEAR_OREFLAG(&huart2);
    __HAL_UART_FLUSH_DRREGISTER(&huart2);
    ble_rx_arm_dma();
}
