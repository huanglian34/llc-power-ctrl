# 更新日志 (Changelog)

## v1.0.4 (Build 5) - 2026-12-31

### 上位机与移动端 (`llc_power_app`)
- 温度状态卡片改为 `A / B` 双探头并列显示（独立按探头温度着色，右上角显示 `OTP` 阈值或升温/高温/过温胶囊，单探头缺失显示 `--`，`flex: 11/9` 兼顾窄屏缩放）。
- 修复手机端顶部栏缺少 `SafeArea` 与 `SystemUiOverlayStyle` 导致的重叠状态栏及下方约 `70dp` 空白带问题，新增 `_MobileScaffoldBar`（`56dp` 高度，自动适配亮/暗状态栏图标）。
- 补齐双温度并列显示与 Android 状态栏顶部间距回归测试。

### 发布与 CI
- 启用固定 Android Release 正式签名（PKCS12 Keystore），从本版起消除临时 `debug` 签名导致的覆盖更新冲突（首次从旧版 `v1.0.3` 升级需卸载重装一次）。
- GitHub Actions 依赖全面升级至 Node.js 24 主版本（`checkout@v7`、`setup-java@v6`、`upload-artifact@v7`、`download-artifact@v8`、`action-gh-release@v3`）。

## v1.0.3 (Build 4) - 2026-12-31

### 固件与协议 (STM32F103C6T6 · 协议 v1.1)
- 协议升级至 `v1.1`，新增 `SYS_ACT_SAVE_USER_CFG (0x07)`、`SYS_ACT_RESET_USER_CFG (0x08)`、`PARAM_TARGET_VOUT_MV (0x0A)`、`PARAM_TARGET_IOUT_MA (0x0B)`、`PARAM_FAN_STATE (0x0C)` 与 `PROTO_ERR_NOT_STANDBY (0x05)`。
- 1 KB 末页 Flash (`0x08007C00..0x08007FFF`) 改为双区布局：前 `256 B` 保留 V2 校准表（兼容既有校准数据，无需重校准），后 `768 B` 实现 24 槽 × `32 B` 追加写磨损均衡用户配置区（保护阈值、开机默认电压/电流、风扇模式/占空比）。
- `PA4/PA7` ADC 通道与引脚映射调整，并更新 NTC 为 `10kΩ B3950` (`MF52B103F3950L060`) R-T 查表曲线。
- 调整 `main.c` 初始化顺序确保恢复的风扇手动状态不被覆盖；`Power_Init()` 上电默认保持 `STANDBY` (`MCU_BLK=HIGH`)。

### 上位机 (`llc_power_app`)
- 界面全面迁移至 `prism_ui`，重构监控台、校准、调试、设置与弹窗组件，新增液态玻璃与配色风格设置。
- 新增醒目温控与风扇状态栏 (`ThermalFanStrip`)，动态跟踪 `OTP` 阈值、双探头温度及风扇自动/手动状态与转速动画。
- 实时 V/I 波形升级：支持「整体 / 局部」缩放切换、时间窗口 (`全部 / 120 / 30`)、高度展开及拖动十字光标回看，并增加右侧 Y 轴留白避免数值遮挡曲线。
- 完善重连与持久化同步：区分「已生效值」与「编辑草稿」，连接后自动同步设备 `v1.1` 参数与状态；在快捷控压卡片底部新增「上电默认」设置与「存当前」快捷入口。
- 移动端与稳定性加固：Android 12+ 蓝牙权限细分、APK ABI 精确匹配与安装权限检查、断线回调防重入、窄屏与键盘弹出布局溢出修复、后台回前台主动刷新遥测、记住上次 BLE 设备地址。
- 补齐桌面端、设备同步、头部组件、移动端加固及扫频会话等单元测试。

### 工程整理
- 移除旧版 Python/前端 `DAC_Tool/`，归档 `Doc/LLC第一次改版.pdf`，同步更新 `Doc/Comm_Protocol_Spec.md` 至 v1.1。

## v1.0.2 (Build 3) - 2026-12-26
- 持久化 V/I 草稿与快捷预设、确认弹窗、设置页面、GitCode 多源自动更新与 SHA-256 校验。

## v1.0.1 - 2026-12-18
- Riverpod 架构重构、Logo 与动效、GitHub 自动更新与 CI 打包工作流。
