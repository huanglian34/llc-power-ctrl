# Flutter 常用命令速查（`llc_power_app`）

> 所有命令默认在 `d:\Desktop\LLC\llc-power-ctrl\llc_power_app` 目录下执行。

```powershell
cd d:\Desktop\LLC\llc-power-ctrl\llc_power_app
```

---

## 1. 环境与设备查看

```powershell
# 查看当前连接的可用设备（Windows / Android 手机 / 模拟器）
flutter devices

# 检查 Flutter / Android / Windows 工具链环境
flutter doctor -v

# 查看 Flutter 与 Dart 版本
flutter --version
```

---

## 2. 依赖管理与清理

```powershell
# 获取/同步 pubspec.yaml 依赖
flutter pub get

# 升级依赖到兼容最新版本
flutter pub upgrade

# 查看可更新依赖列表
flutter pub outdated

# 清理构建缓存（遇到奇怪编译报错时执行）
flutter clean
flutter pub get
```

---

## 3. 调试运行

```powershell
# 运行 Windows 桌面端（Debug 模式，支持热重载）
flutter run -d windows

# 运行 Android 真机（需开启 USB 调试）
flutter run -d android

# 指定设备 ID 运行（设备 ID 从 flutter devices 获取）
flutter run -d <device_id>

# 以 Release 性能模式运行 Windows 桌面端
flutter run -d windows --release
```

**运行中终端快捷键：**
- `r`：Hot Reload（热重载，保留当前页面状态）
- `R`：Hot Restart（热重启，重置状态）
- `q`：退出运行
- `c`：清屏

---

## 4. 打包发布（Build）

### Windows 桌面端
```powershell
# 编译 Windows Release 版本
# 输出目录：build\windows\x64\runner\Release\
flutter build windows --release
```

### Android APK
```powershell
# 打通用单包 APK（兼容常见手机，体积较大）
# 输出：build\app\outputs\flutter-apk\app-release.apk
flutter build apk --release

# 按 CPU 架构分包（推荐，体积更小，常用 arm64-v8a）
# 输出：build\app\outputs\flutter-apk\app-arm64-v8a-release.apk
flutter build apk --release --split-per-abi

# 打 Google Play 用的 AAB 包
flutter build appbundle --release
# 安卓打包命令 打包单一版本 体积小
flutter build apk --release --target-platform android-arm64

flutter install --release

```

---

## 5. 代码检查、格式化与测试

```powershell
# 全项目静态分析（检查语法错误、未使用导入、Lint 警告）
flutter analyze

# 仅分析单个文件（速度更快）
dart analyze lib/widgets/vout_lut_calib_panel.dart

# 自动修复常见机械 Lint 问题
dart fix --apply

# 统一格式化 lib 目录下所有 Dart 代码
dart format lib

# 运行单元测试 / Widget 测试
flutter test
```

---

## 6. 一键常用组合（PowerShell 直接复制）

```powershell
# 清理 + 同步依赖 + 静态检查
flutter clean; flutter pub get; flutter analyze

# 静态检查通过后直接打包 Android arm64 APK
flutter analyze; if ($LASTEXITCODE -eq 0) { flutter build apk --release --split-per-abi }
# 静态检查通过后直接打包 Windows Release
flutter analyze; if ($LASTEXITCODE -eq 0) { flutter build windows --release }
```
