# LLC 数控电源硬件原理图解析与软件开发规格书

> **对应硬件**：[LLC.pdf](file:///d:/Desktop/C8T6/Doc/LLC.pdf)（津工电子 LLC 开关电源 20261204）  
> **对应工程**：[DAC.ioc](file:///d:/Desktop/C8T6/DAC/DAC.ioc)（STM32F103C6T6A，72 MHz，HAL 库 + Keil MDK-ARM）

---

## 1. 系统硬件架构总览

本板卡是一套 **AC-DC 数控恒压恒流（CV/CC）LLC 开关电源**，功率级与数字控制板通过 17-Pin 2.0mm 排针（`JP1` / `JN1`）互联，整体由四大模块组成：

```text
AC 220V ──▶ [EMI滤波 + 整流桥] ──▶ [PFC级: UCC28180] ──▶ 390V 母线
                                                              │
                    ┌─────────────────────────────────────────┴──────────────────────┐
                    ▼                                                                ▼
           [辅助电源: UC2844]                                             [LLC 主功率级: UCC256403A]
             ├── 原边 Pri_15V (供 PFC/LLC IC)                              ├── 半桥逆变 (TK040N65Z ×2)
             └── 副边 Sec_15V                                              └── 同步整流 (UCC24624 + IPP076N15N5 ×2)
                  ├── 散热风扇 (15V, Q1 PWM调速)                                      │
                  ├── 78L10 ──▶ 10V_A (副边运放/光耦/5V稳压)                          ▼
                  └── SSP1117 ──▶ 3.3V (MCU / 蓝牙 / 运放U3 / TL431)          VOUT / VOUT- (XT90PW)
                                                                                      │
                    ┌─────────────────────────────────────────────────────────────────┘
                    ▼
          [副边模拟环路 + MCU 数字控制 (STM32F103C6T6A)]
            ├── 模拟闭环: TL103W (U25A 恒压 + U25B 恒流) ──▶ 光耦 U26 ──▶ UCC256403A FB
            ├── 开关/OVP: MCU_BLK (Q20) + TL431 (U31, 77.75V) ──▶ 光耦 U28 ──▶ UCC256403A BLK
            ├── 数模给定: TIM1 CH1/CH2 PWM ──▶ 推挽反相 + 2阶RC + TLV9062 ──▶ DAC_CV / DAC_CC
            ├── 遥测采集: 6路 ADC1 (输出电压/电流、DAC_CV/CC 回采、双路 NTC 温度)
            └── 通信接口: USART1 (上位机调试串口 H3) + USART2 (CH9141K 蓝牙透传)
```

---

## 2. MCU 引脚、外设与 DMA/中断资源分配

### 2.1 引脚映射表（STM32F103C6T6A，LQFP48）

| 引脚 | 物理脚号 | 原理图网络名 | CubeMX 配置 | 方向/类型 | 功能说明 |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `PD0` / `PD1` | 5 / 6 | `OSC_IN` / `OSC_OUT` | `RCC_OSC_IN/OUT` | 时钟 | 外部 8 MHz 晶振 `X2`（PLL ×9 = 72 MHz） |
| `PA13` / `PA14` | 34 / 37 | `SWDIO` / `SWCLK` | `SYS_SWD` | 调试 | 接 `H2`（4-Pin 2.54mm 调试口，自动释放 `PB3`） |
| `PA8` | 29 | **`PWM_CV`** | `TIM1_CH1` | PWM 输出 | 恒压设定 PWM-DAC（28.8 kHz，**硬件反相**） |
| `PA9` | 30 | **`PWM_CC`** | `TIM1_CH2` | PWM 输出 | 恒流设定 PWM-DAC（28.8 kHz，**硬件反相**） |
| `PB3` | 39 | `TM2CH2_FAN` | `TIM2_CH2` (Partial Remap 1) | PWM 输出 | 散热风扇调速（25 kHz，正逻辑驱动 `Q1` AO3400） |
| `PA4` | 14 | `MCU_ADC_V` | `ADC1_IN4` (Rank 1) | 模拟输入 | 输出电压 `VOUT` 分压采样（1/25 分压） |
| `PA5` | 15 | `DAC_CV` | `ADC1_IN5` (Rank 2) | 模拟输入 | `DAC_CV` 实际模拟电压回采（0 ~ 2.5 V） |
| `PA6` | 16 | `MCU_ADC_A` | `ADC1_IN6` (Rank 3) | 模拟输入 | 输出电流 `INA180` 放大输出采样 |
| `PA7` | 17 | `DAC_CC` | `ADC1_IN7` (Rank 4) | 模拟输入 | `DAC_CC` 实际模拟电压回采（0 ~ 2.5 V） |
| `PB0` | 18 | `TEMP_A` | `ADC1_IN8` (Rank 5) | 模拟输入 | NTC 温度传感器 A（`RT1`） |
| `PB1` | 19 | `TEMP_B` | `ADC1_IN9` (Rank 6) | 模拟输入 | NTC 温度传感器 B（`RT3`） |
| `PB11` | 22 | `MCU_BLK` | `GPIO_Output` (初始 Low) | 数字输出 | LLC 主电源使能/关断控制（**High = 关断，Low = 开启**） |
| `PA1` | 11 | `BLE_AT` | `GPIO_Output` (初始 High) | 数字输出 | `CH9141K` AT 模式控制（**Low = AT 配置，High = 透传**） |
| `PB6` / `PB7` | 42 / 43 | `USART1_TX` / `RX` | `USART1` (Remap) | 串口 | 上位机/调试串口（接 `H3`，115200 8N1） |
| `PA2` / `PA3` | 12 / 13 | `UART2_TX` / `RX` | `USART2` | 串口 | 蓝牙模块 `CH9141K` 通信（115200 8N1） |
| `PA11` / `PA12` | 32 / 33 | `CAN_RX` / `TX` | 未启用（预留） | 预留 | 原理图未放置收发器，当前 `.ioc` 已关闭 CAN |

> 其余引出测试点：`PB2`(TP3)、`PB8`(TP7)、`PB9`(TP8)、`PB10`(TP9)、`PB13`(TP10)、`PB14`(TP11)、`PB15`(TP12)。

### 2.2 DMA1 通道与 NVIC 优先级规划

| DMA 通道 | 绑定请求 | 方向 / 模式 / 位宽 | NVIC 抢占优先级 | 用途与说明 |
| :--- | :--- | :--- | :---: | :--- |
| `DMA1_Channel1` | `ADC1` | 外设→内存 / Circular / HalfWord | 2 | 6 路 ADC 自动循环刷新至 `uint16_t adc_buf[6]` |
| `DMA1_Channel4` | `USART1_TX` | 内存→外设 / Normal / Byte | 1 | 上位机串口非阻塞环形发送 |
| `DMA1_Channel5` | `USART1_RX` | 外设→内存 / Circular / Byte | 1 | 上位机串口 DMA + IDLE 空闲中断接收 |
| `DMA1_Channel6` | `TIM1_CH3` | 内存→外设 / Circular / HalfWord | 0（运行期关闭 IRQ） | TIM1 DMA Burst 10 周期 Sigma-Delta 抖动，0% CPU 占用 |

> **关键约束**：`USART2_RX` 的硬件 DMA 通道同为 `DMA1_Channel6`，与 `TIM1_CH3` 冲突。因此蓝牙串口 `USART2` **不启用 RX DMA**，统一使用 `USART2_IRQn`（抢占优先级 2）中断接收。

---

## 3. 核心模拟电路解析与换算公式

### 3.1 PWM-DAC 电路（`PWM_CV` / `PWM_CC` → `DAC_CV` / `DAC_CC`）

- **参考基准**：`3.3V` → `R149`(100 Ω) → `U32`(`TL431`)，产生精密基准 $V_{\text{REF}} = 2.500\text{ V}$。
- **电平转换（推挽反相级）**：
  - `PA8` (`PWM_CV`) → `Q21` (`BSS84` P-MOS 接 $V_{\text{REF}}$) + `Q23` (`2N7002` N-MOS 接地)，栅极有 `R159`(100 kΩ) 上拉至 3.3 V。
  - `PA9` (`PWM_CC`) → `Q22` (`BSS84`) + `Q24` (`2N7002`)，栅极有 `R160`(100 kΩ) 上拉至 3.3 V。
  - **反相特性**：MCU 输出高电平 → 下管导通 → 输出 0 V；MCU 输出低电平 → 上管导通 → 输出 2.500 V。固件中将 `TIM1` 输出极性设为 `LOW`（`TIM_CCER_CC1P | TIM_CCER_CC2P`）即可补偿为正逻辑：
    $$V_{\text{DAC}} = \frac{\text{CCR}}{\text{ARR} + 1} \times 2.500\text{ V}$$
- **滤波与缓冲**：2 阶 RC 低通滤波（`5.1kΩ + 1µF` 串联 `10kΩ + 1µF`，截止频率约 15 Hz，建立时间约 60~100 ms）→ `U3` (`TLV9062IDR` 轨到轨运放跟随器) 输出 `DAC_CV` / `DAC_CC`。
- **分辨率**：`TIM1` 时钟 72 MHz，`ARR = 2499`（28.8 kHz，硬件步进 1 mV），配合 10 周期 Sigma-Delta 抖动，理论分辨率达 **0.1 mV**。

---

### 3.2 恒压环路（`DAC_CV` → `VOUT`）

`U25A` (`TL103WAIDR`) 内部自带精密基准 $V_{\text{REF}} = 2.500\text{ V}$ 接同相端（Pin 3），反相端（Pin 2）汇接三条支路：
- 输出反馈：`VOUT` 经 `R115`(20 Ω) + `R121`(100 kΩ) = `100.02 kΩ`
- 下拉电阻：`R129` = `6.8 kΩ` 接 `SGND`
- 数控注入：`DAC_CV` 经 `R128` = `11.0 kΩ`

由反相端节点 KCL（$V_- = 2.500\text{ V}$）：
$$\frac{V_{\text{OUT}} - 2.5}{100.02} + \frac{V_{\text{DAC\_CV}} - 2.5}{11.0} - \frac{2.5}{6.8} = 0$$

整理得**恒压传递函数**：
$$V_{\text{OUT}} = 62.004 - 9.0927 \times V_{\text{DAC\_CV}} \quad (\text{V})$$

逆向设定公式（已知目标电压 $V_{\text{target}}$ 求 $V_{\text{DAC\_CV}}$）：
$$V_{\text{DAC\_CV}} = \frac{62.004 - V_{\text{target}}}{9.0927} \quad (\text{V})$$

- **调节范围**：
  - $V_{\text{DAC\_CV}} = 2.500\text{ V} \implies V_{\text{OUT,min}} \approx \mathbf{39.27\text{ V}}$
  - $V_{\text{DAC\_CV}} = 0.000\text{ V} \implies V_{\text{OUT,max}} \approx \mathbf{62.00\text{ V}}$
- **电压调节精度**：0.1 mV 的 DAC 步进对应约 **0.91 mV** 的输出电压步进。

---

### 3.3 恒流环路（`DAC_CC` → `IOUT`）

1. **电流采样放大（`U21`）**：
   - 采样电阻：`R106` (0.01 Ω) $\parallel$ `R112` (0.01 Ω) = $R_{\text{shunt}} = 5\text{ m}\Omega$（原理图标注 0.01 Ω × 2；BOM 描述写有 5 mΩ，**请以实测焊料阻值为准**）。
   - 检流运放：`U21` 原理图标注 `INA180A1IDBVR`（增益 $G = 20\text{ V/V}$），但 BOM 描述为 `INA180A2IDBVR`（增益 $G = 50\text{ V/V}$），**软件中应将电流增益/灵敏度设为可校准参数**。
   - 检流输出电压：$V_{\text{ISENSE}} = I_{\text{OUT}} \times R_{\text{shunt}} \times G_{\text{INA}}$。
2. **恒流基准节点 `IREF`（`U25B` Pin 5）**：
   - `VREF` (2.5 V) 经 `R133` (14 kΩ) 上拉，`R151` (51 kΩ) + `R155` (5.1 kΩ) = `56.1 kΩ` 下拉（不接 MCU 时默认分压为 **2.000 V**）。
   - `DAC_CC` 经 `R152` (100 Ω) 注入 `IREF`，主导该节点电位：
     $$V_{\text{IREF}} \approx 0.99115 \times V_{\text{DAC\_CC}} + 0.01770 \quad (\text{V})$$
3. **恒流传递函数**（稳态时 $V_{\text{ISENSE}} = V_{\text{IREF}}$）：
   $$I_{\text{OUT\_CC}} = \frac{0.99115 \times V_{\text{DAC\_CC}} + 0.01770}{R_{\text{shunt}} \times G_{\text{INA}}}$$
   - 若实贴 **`INA180A1` (20 V/V) + 5 mΩ**（灵敏度 `0.10 V/A`）：$I_{\text{CC}} \approx 9.91 \times V_{\text{DAC\_CC}} + 0.18\text{ A}$（范围 **0.18 A ~ 25.0 A**）。
   - 若实贴 **`INA180A2` (50 V/V) + 5 mΩ**（灵敏度 `0.25 V/A`）：$I_{\text{CC}} \approx 3.96 \times V_{\text{DAC\_CC}} + 0.07\text{ A}$（范围 **0.07 A ~ 10.0 A**）。

---

### 3.4 6 路 ADC 采集换算公式

12-bit 右对齐（`RAW` $\in [0, 4095]$），$V_{\text{ADC}} = \frac{\text{RAW}}{4095} \times V_{\text{DDA}}$（$V_{\text{DDA}} \approx 3.300\text{ V}$）：

| DMA 索引 | 通道 | 信号名 | 前端电路 | 物理量换算公式 | 量程 |
| :---: | :---: | :--- | :--- | :--- | :--- |
| `[0]` | `IN4` (`PA4`) | `MCU_ADC_V` | `(120k+120k) / 10k` 分压 + `10nF` | $V_{\text{OUT}} = 25.0 \times V_{\text{ADC}}$ | 0 ~ 82.5 V |
| `[1]` | `IN5` (`PA5`) | `DAC_CV` | `U3B` 直接输出 | $V_{\text{DAC\_CV}} = V_{\text{ADC}}$ | 0 ~ 2.50 V |
| `[2]` | `IN6` (`PA6`) | `MCU_ADC_A` | `U21` 输出 + `100Ω/10nF` | $I_{\text{OUT}} = \frac{V_{\text{ADC}} - V_{\text{zero}}}{R_{\text{shunt}} \cdot G_{\text{INA}}}$ | 33 A (A1) / 13.2 A (A2) |
| `[3]` | `IN7` (`PA7`) | `DAC_CC` | `U3A` 直接输出 | $V_{\text{DAC\_CC}} = V_{\text{ADC}}$ | 0 ~ 2.50 V |
| `[4]` | `IN8` (`PB0`) | `TEMP_A` | `2kΩ` 上拉 + `4.7kΩ NTC` 下拉 | $R_{\text{NTC}} = 2000 \times \frac{\text{RAW}}{4095 - \text{RAW}}$ | 查表或 B 值换算 |
| `[5]` | `IN9` (`PB1`) | `TEMP_B` | `2kΩ` 上拉 + `4.7kΩ NTC` 下拉 | $R_{\text{NTC}} = 2000 \times \frac{\text{RAW}}{4095 - \text{RAW}}$ | 查表或 B 值换算 |

> **温度换算**：$T(^\circ\text{C}) = \dfrac{1}{\frac{1}{298.15} + \frac{1}{B}\ln\!\left(\frac{R_{\text{NTC}}}{4700}\right)} - 273.15$（$R_{25} = 4700\text{ }\Omega$，$B$ 值以实际 NTC 规格书为准，常见 3950 K；温度升高时 `RAW` 降低）。

---

### 3.5 数字控制与保护电路逻辑

1. **LLC 开关机控制（`PB11` / `MCU_BLK`）与硬件 OVP**：
   - `MCU_BLK = HIGH (1)` → `Q20` 导通 → 光耦 `U28` 导通 → 原边 `UCC256403A` 的 `BLK` 脚被 `R145`(51 kΩ) 并联拉低至 ~0.92 V（低于关断阈值 ~1.0 V）→ **强制关闭 LLC 输出**。
   - `MCU_BLK = LOW (0)` → `Q20` 截止 → `BLK` 恢复正常分压 ~3.21 V → **允许 LLC 正常工作**。
   - **硬件 OVP**：副边 `U31` (`TL431`) 经 `R147`(301 kΩ) / `R150`(10 kΩ) 监测 `VOUT`，硬件过压保护阈值：
     $$V_{\text{OVP}} = 2.5 \times \left(1 + \frac{301}{10}\right) = \mathbf{77.75\text{ V}}$$
2. **散热风扇控制（`PB3` / `TM2CH2_FAN`）**：
   - `TIM2_CH2` 25 kHz PWM（`ARR = 2879`），高电平驱动 `Q1` (`AO3400`) 导通，占空比 `0% ~ 100%` 线性调速。
3. **蓝牙模块（`U37` / `CH9141K`）**：
   - `PA1` (`BLE_AT`) = `HIGH` 为正常串口透传模式；拉低 `LOW` 进入 AT 指令配置模式（可配置蓝牙名称、波特率等）。

---

## 4. 硬件注意事项与待核实清单（上电前必看）

1. **上电电压防冲高时序（极其重要）**：
   - MCU 复位期间 `PA8` 为高阻态，外部 `R159` (100 kΩ) 上拉使其为高电平 → 反相推挽输出 **`DAC_CV = 0 V`** → 对应 LLC 目标电压 **62.0 V（最大值）**！
   - **软件对策**：开机初始化时应先拉高 `MCU_BLK`（关闭 LLC），初始化 `TIM1` 输出安全默认电压（如 `DAC_CV = 2.50 V` 对应最低压 ~39.3 V，或目标开机电压），延时 **100 ms** 待 2 阶 RC 滤波器稳定后，再拉低 `MCU_BLK` 开启主电源。
2. **原理图/BOM 差异核实**：
   - **`U21` 型号**：原理图标 `INA180A1IDBVR` (20 V/V)，BOM 描述为 `INA180A2IDBVR` (50 V/V)，请核对 PCB 实物丝印。
   - **`R106` / `R112` 阻值**：原理图标 `0.01`（并联 5 mΩ），BOM 描述为 `5mΩ`（若两颗 5 mΩ 并联则为 2.5 mΩ），请核对实物阻值。
   - **`D16` 稳压管方向**：原理图备注 *"D16 封装画反了注意下次修改"*，上电前务必确认 `5V` 轨电压正常（正常约 5.0 V，供 `U21` 使用），否则电流采样无输出或损坏 `U21`。

---

## 5. 后续软件架构与开发路线规划

### 5.1 建议软件模块分层（`DAC/User/`）

| 模块文件 | 职责 | 依赖外设 |
| :--- | :--- | :--- |
| `pwm_dac.c / .h`（已有） | 双路高分辨率 PWM-DAC（0.1 mV 步进）与硬件通道抽象 | `TIM1` + `DMA1_Ch6` |
| `adc_monitor.c / .h` | 6 路 DMA 后台采集、滑动/中值滤波、物理量换算（V/I/T/DAC回采）与空载零偏校准 | `ADC1` + `DMA1_Ch1` |
| `power_ctrl.c / .h` | 电源状态机（待机/软启/运行/保护）、V/I 目标设定、斜坡软启动、数字微调校准、OVP/OCP/OTP 软件保护 | `MCU_BLK` + `pwm_dac` + `adc_monitor` |
| `fan_ctrl.c / .h` | 基于 `TEMP_A` / `TEMP_B` 和输出功率的迟滞温控风扇曲线（如 40°C 起转、70°C 满速） | `TIM2_CH2` |
| `comm_proto.c / .h` | 统一指令解析与遥测上报协议，同时支持有线调试串口与蓝牙透传 | `USART1` (DMA+IDLE) + `USART2` (IRQ) |
| `ble_ch9141.c / .h` | `CH9141K` 透传收发缓冲与可选 AT 参数配置 | `USART2` + `BLE_AT` |

### 5.2 推荐开发与联调顺序

1. **阶段 1 — CubeMX 重新生成 & 基础验证**：
   - 使用已修正的 [DAC.ioc](file:///d:/Desktop/C8T6/DAC/DAC.ioc) 生成代码并编译烧录。
   - 不接强电（仅副边 15V/3.3V 供电），通过上位机验证 `CV=` / `CC=` 指令与实际 `DAC_CV` / `DAC_CC` 电压一致（确认通道不再反接）。
2. **阶段 2 — ADC 遥测与回采闭环**：
   - 实现 `adc_monitor`，串口打印 6 路原始值与换算值，验证 `DAC_CV`/`DAC_CC` 回采精度及双路 NTC 常温读数。
3. **阶段 3 — 开关机控制与风扇调速**：
   - 实现 `MCU_BLK` 开关机命令与安全上电时序、风扇手动/温控 PWM 调速，配合实测确认 `U21` 电流采样比例系数。
4. **阶段 4 — 蓝牙通信与保护状态机**：
   - 接入 `USART2` (`CH9141K`) 复用同一套文本指令协议，完善软件 OVP/OCP/OTP 保护与上位机遥测显示。
