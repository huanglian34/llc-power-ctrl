#include "ble_ch9141.h"
#include "usart.h"
#include <string.h>

#define BLE_RX_RING_SIZE    64U
#define BLE_TX_RING_SIZE    128U
#define BLE_AT_RESP_MAX     48U

static uint8_t           s_rx_byte = 0U;
static uint8_t           s_rx_ring[BLE_RX_RING_SIZE];
static volatile uint16_t s_rx_head = 0U;
static volatile uint16_t s_rx_tail = 0U;

static uint8_t           s_tx_ring[BLE_TX_RING_SIZE];
static volatile uint16_t s_tx_head = 0U;
static volatile uint16_t s_tx_tail = 0U;
static volatile uint16_t s_tx_busy_len = 0U;

static uint32_t irq_save_disable(void)
{
    uint32_t primask = __get_PRIMASK();
    __disable_irq();
    return primask;
}

static void irq_restore(uint32_t primask)
{
    if (primask == 0U)
    {
        __enable_irq();
    }
}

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

    tail = s_tx_tail;
    head = s_tx_head;
    chunk = (head > tail) ? (head - tail) : (BLE_TX_RING_SIZE - tail);
    s_tx_busy_len = chunk;
    irq_restore(primask);

    /* 优先走 DMA1_Channel7 非阻塞发送；若 CubeMX 尚未生成 hdmatx 则自动回退为中断非阻塞发送 */
    HAL_StatusTypeDef st = (huart2.hdmatx != NULL)
                               ? HAL_UART_Transmit_DMA(&huart2, &s_tx_ring[tail], chunk)
                               : HAL_UART_Transmit_IT(&huart2, &s_tx_ring[tail], chunk);
    if (st != HAL_OK)
    {
        primask = irq_save_disable();
        s_tx_busy_len = 0U;
        irq_restore(primask);
    }
}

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

void BLE_Init(void)
{
    s_rx_head = 0U;
    s_rx_tail = 0U;
    s_tx_head = 0U;
    s_tx_tail = 0U;
    s_tx_busy_len = 0U;

    /* 启动中断接收前完成一次性名称校验/设置 */
    ble_ensure_device_name();

    __HAL_UART_CLEAR_OREFLAG(&huart2);
    __HAL_UART_FLUSH_DRREGISTER(&huart2);
    (void)HAL_UART_Receive_IT(&huart2, &s_rx_byte, 1U);
}

uint8_t BLE_ReadByte(uint8_t *out_byte)
{
    if (out_byte == NULL || s_rx_head == s_rx_tail)
    {
        return 0U;
    }

    *out_byte = s_rx_ring[s_rx_tail];
    s_rx_tail = (uint16_t)((s_rx_tail + 1U) % BLE_RX_RING_SIZE);
    return 1U;
}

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

void BLE_OnRxCpltISR(void)
{
    uint16_t next = (uint16_t)((s_rx_head + 1U) % BLE_RX_RING_SIZE);
    if (next != s_rx_tail)
    {
        s_rx_ring[s_rx_head] = s_rx_byte;
        s_rx_head = next;
    }
    (void)HAL_UART_Receive_IT(&huart2, &s_rx_byte, 1U);
}

void BLE_OnTxCpltISR(void)
{
    s_tx_tail = (uint16_t)((s_tx_tail + s_tx_busy_len) % BLE_TX_RING_SIZE);
    s_tx_busy_len = 0U;
    ble_tx_kick();
}

void BLE_OnErrorISR(void)
{
    __HAL_UART_CLEAR_OREFLAG(&huart2);
    __HAL_UART_FLUSH_DRREGISTER(&huart2);
    (void)HAL_UART_Receive_IT(&huart2, &s_rx_byte, 1U);
}
