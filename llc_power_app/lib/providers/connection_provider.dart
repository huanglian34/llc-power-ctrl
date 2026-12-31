import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/protocol.dart';
import '../data/transports/ble_ch9141_transport.dart';
import '../data/transports/win_serial_transport.dart';
import '../models/power_models.dart';
import 'control_provider.dart';
import 'logs_provider.dart';
import 'session_provider.dart';
import 'settings_provider.dart';
import 'telemetry_provider.dart';

class ConnectionStateData {
  final String transportMode; // 'serial' | 'ble'
  final List<SerialPortItem> serialPorts;
  final String selectedSerialPort;
  final List<BleDeviceItem> bleDevices;
  final String selectedBleAddress;
  final bool scanning;
  final bool connecting;
  final ConnectionStatus status;

  const ConnectionStateData({
    required this.transportMode,
    this.serialPorts = const [],
    this.selectedSerialPort = '',
    this.bleDevices = const [],
    this.selectedBleAddress = '',
    this.scanning = false,
    this.connecting = false,
    this.status = const ConnectionStatus(),
  });

  bool get isSerialSupported => Platform.isWindows;

  ConnectionStateData copyWith({
    String? transportMode,
    List<SerialPortItem>? serialPorts,
    String? selectedSerialPort,
    List<BleDeviceItem>? bleDevices,
    String? selectedBleAddress,
    bool? scanning,
    bool? connecting,
    ConnectionStatus? status,
  }) {
    return ConnectionStateData(
      transportMode: transportMode ?? this.transportMode,
      serialPorts: serialPorts ?? this.serialPorts,
      selectedSerialPort: selectedSerialPort ?? this.selectedSerialPort,
      bleDevices: bleDevices ?? this.bleDevices,
      selectedBleAddress: selectedBleAddress ?? this.selectedBleAddress,
      scanning: scanning ?? this.scanning,
      connecting: connecting ?? this.connecting,
      status: status ?? this.status,
    );
  }
}

final winSerialTransportProvider = Provider<WinSerialTransport>((ref) {
  final transport = WinSerialTransport();
  ref.onDispose(() {
    unawaited(transport.close());
  });
  return transport;
});

final bleTransportProvider = Provider<BleCh9141Transport>((ref) {
  final transport = BleCh9141Transport();
  ref.onDispose(() {
    unawaited(transport.close());
  });
  return transport;
});

class ConnectionNotifier extends Notifier<ConnectionStateData> {
  @override
  ConnectionStateData build() {
    final isSerial = Platform.isWindows;
    if (ref.read(autoInitProvider) && isSerial) {
      unawaited(Future.microtask(refreshSerialPorts));
    }
    ref.listen<String>(
      settingsProvider.select((s) => s.lastBleAddress),
      (prev, next) {
        if (next.isNotEmpty && state.selectedBleAddress.isEmpty) {
          state = state.copyWith(selectedBleAddress: next);
        }
      },
    );
    final savedBle = ref.read(settingsProvider).lastBleAddress;
    return ConnectionStateData(
      transportMode: isSerial ? 'serial' : 'ble',
      selectedBleAddress: savedBle,
    );
  }

  WinSerialTransport get _serial => ref.read(winSerialTransportProvider);
  BleCh9141Transport get _ble => ref.read(bleTransportProvider);

  void _log(String msg, [LogLevel level = LogLevel.info]) {
    ref.read(logsProvider.notifier).addLog(msg, level);
  }

  void selectBleAddress(String address) {
    state = state.copyWith(selectedBleAddress: address);
  }

  void selectSerialPort(String port) {
    state = state.copyWith(selectedSerialPort: port);
  }

  Future<void> setTransportMode(String mode) async {
    if (mode != 'serial' && mode != 'ble') return;
    if (mode == 'serial' && !Platform.isWindows) return;
    if (state.status.connected) {
      await disconnect(silent: true);
    }
    state = state.copyWith(transportMode: mode);
    if (mode == 'serial') {
      await refreshSerialPorts();
    }
  }

  Future<List<SerialPortItem>> refreshSerialPorts() async {
    if (!Platform.isWindows) return const [];
    final ports = await WinSerialTransport.listPorts();
    if (!ref.mounted) return const [];
    String selected = state.selectedSerialPort;
    if (ports.isNotEmpty) {
      if (!ports.any((p) => p.device == selected)) {
        selected = ports.first.device;
      }
    } else {
      selected = '';
    }
    state = state.copyWith(
      serialPorts: ports,
      selectedSerialPort: selected,
    );
    return ports;
  }

  Future<void> connectSerial(String portName, {int baudRate = 115200}) async {
    if (!Platform.isWindows) {
      throw Exception('当前平台不支持串口直连，请使用 BLE 蓝牙');
    }
    if (state.connecting) return;
    await disconnect(silent: true);

    final dev = portName.split(' - ').first.trim();
    if (dev.isEmpty) throw Exception('请先选择有效的串口');

    state = state.copyWith(connecting: true, selectedSerialPort: dev);
    _log('正在打开串口 $dev @ $baudRate ...', LogLevel.info);

    final session = ref.read(powerSessionProvider);
    try {
      await _serial.open(
        portName: dev,
        baudRate: baudRate,
        onData: session.handleRawRx,
        onError: (err) {
          _log('串口异常: $err', LogLevel.err);
          unawaited(disconnect(silent: true));
        },
      );
      session.attach(_serial);

      state = state.copyWith(
        connecting: false,
        status: ConnectionStatus(
          connected: true,
          mode: 'serial',
          target: dev,
          targetName: dev,
        ),
      );
      _log('已打开串口 $dev @ $baudRate', LogLevel.ok);

      unawaited(syncFromDevice(enableStreamAfter: true));
    } catch (e) {
      session.detach();
      await _serial.close();
      state = state.copyWith(connecting: false);
      _log('串口打开失败: $e', LogLevel.err);
      rethrow;
    }
  }

  bool _isRealName(String? name) {
    if (name == null) return false;
    final t = name.trim();
    return t.isNotEmpty && t.toLowerCase() != 'unknown';
  }

  String _resolveBleName(
    String address, {
    List<BleDeviceItem>? devices,
    String? fallbackName,
  }) {
    final list = devices ?? state.bleDevices;
    final lower = address.toLowerCase();
    for (final d in list) {
      if (d.address.toLowerCase() == lower) {
        if (_isRealName(d.name)) return d.name.trim();
        if (_isRealName(d.localName)) return d.localName.trim();
      }
    }
    if (_isRealName(fallbackName)) return fallbackName!.trim();
    return address;
  }

  ConnectionStatus _syncConnectedBleName(
      ConnectionStatus status, List<BleDeviceItem> devices) {
    if (!status.connected || status.mode != 'ble') return status;
    final resolved = _resolveBleName(
      status.target,
      devices: devices,
      fallbackName: status.targetName,
    );
    if (resolved != status.targetName && _isRealName(resolved)) {
      return status.copyWith(targetName: resolved);
    }
    return status;
  }

  Future<List<BleDeviceItem>> scanBle({int timeoutSeconds = 4}) async {
    if (state.scanning) return state.bleDevices;
    state = state.copyWith(scanning: true);
    _log('正在扫描周围 BLE 蓝牙设备 ($timeoutSeconds 秒)...', LogLevel.info);

    try {
      final devices = await _ble.scan(
        timeoutSeconds: timeoutSeconds,
        onDevicesUpdated: (items) {
          if (!ref.mounted) return;
          state = state.copyWith(
            bleDevices: items,
            status: _syncConnectedBleName(state.status, items),
          );
        },
      );
      if (!ref.mounted) return devices;
      String selected = state.selectedBleAddress;
      if (devices.isNotEmpty && !devices.any((d) => d.address == selected)) {
        selected = devices.first.address;
      }
      state = state.copyWith(
        scanning: false,
        bleDevices: devices,
        selectedBleAddress: selected,
        status: _syncConnectedBleName(state.status, devices),
      );
      _log('BLE 扫描完成，发现 ${devices.length} 个设备', LogLevel.ok);
      return devices;
    } finally {
      if (ref.mounted && state.scanning) {
        state = state.copyWith(scanning: false);
      }
    }
  }

  Future<void> connectBle(String address) async {
    if (state.connecting) return;
    await disconnect(silent: true);

    state = state.copyWith(connecting: true, selectedBleAddress: address);
    final initialName = _resolveBleName(address);

    _log('正在连接 BLE 设备 $initialName [$address] ...', LogLevel.info);

    final session = ref.read(powerSessionProvider);
    try {
      final res = await _ble.connect(
        address: address,
        onData: session.handleRawRx,
        onMtuChanged: (m) {
          if (!ref.mounted || !state.status.connected) return;
          final mp = math.max(20, m - 3);
          state = state.copyWith(
            status: state.status.copyWith(
              bleMtu: m,
              bleMaxPayload: mp,
              bleTxChunk: state.status.bleTxChunk.clamp(20, mp),
            ),
          );
        },
        onUnexpectedDisconnect: () {
          if (!ref.mounted) return;
          session.detach();
          ref.read(telemetryProvider.notifier).resetFilter();
          ref.read(controlDraftProvider.notifier).resetSync();
          state = state.copyWith(status: const ConnectionStatus());
          _log('BLE 设备已断开: $address', LogLevel.err);
        },
      );

      session.attach(_ble);

      final finalName = _resolveBleName(
        address,
        fallbackName: res.deviceName.isNotEmpty ? res.deviceName : initialName,
      );

      state = state.copyWith(
        connecting: false,
        status: ConnectionStatus(
          connected: true,
          mode: 'ble',
          target: address,
          targetName: finalName,
          bleMtu: res.mtu,
          bleMaxPayload: res.maxPayload,
          bleTxChunk: res.maxPayload,
          bleNotifyUuid: res.notifyUuid,
          bleWriteUuid: res.writeUuid,
        ),
      );

      _log(
        'BLE 连接成功! Notify=${shortUuid(res.notifyUuid)} '
        'Write=${shortUuid(res.writeUuid)} '
        '(noResp=${res.writeWithoutResponse}, MTU=${res.mtu} B, 载荷=${res.maxPayload} B)',
        LogLevel.ok,
      );
      unawaited(ref.read(settingsProvider.notifier).setLastBleAddress(address));

      unawaited(syncFromDevice(enableStreamAfter: true));
    } catch (e) {
      session.detach();
      await _ble.cleanupRefs();
      state = state.copyWith(connecting: false);
      _log('BLE 连接失败: $e', LogLevel.err);
      rethrow;
    }
  }

  Future<void> disconnect({bool silent = false}) async {
    final wasConnected = state.status.connected;
    final session = ref.read(powerSessionProvider);

    if (_serial.isOpen) {
      try {
        await _serial.write(packFrame(kCmdSetStream, [0, 0]));
      } catch (_) {}
      await _serial.close();
    }

    await _ble.close();
    session.detach();
    ref.read(telemetryProvider.notifier).resetFilter();
    ref.read(controlDraftProvider.notifier).resetSync();
    state = state.copyWith(status: const ConnectionStatus());

    if (wasConnected && !silent) {
      _log('连接已断开', LogLevel.info);
    }
  }

  int _parseHexVerByte(String raw) {
    final s = raw.trim();
    if (s.startsWith('0x') || s.startsWith('0X')) {
      return int.tryParse(s.substring(2), radix: 16) ?? 0;
    }
    return int.tryParse(s) ?? 0;
  }

  /// Reads device info, calibration/protection params, and (on protocol >= 0x11)
  /// active target V/I & fan mode from the MCU so the UI never reverts to defaults.
  Future<void> syncFromDevice({
    bool enableStreamAfter = false,
    bool forceOverwriteDraft = false,
  }) async {
    final session = ref.read(powerSessionProvider);
    if (!session.isAttached) return;

    final info = await session.queryDeviceInfo();
    if (!ref.mounted || !state.status.connected) return;

    for (final p in kParams) {
      if (!ref.mounted || !state.status.connected) return;
      await session.queryParam(p.id);
      await Future.delayed(const Duration(milliseconds: 25));
    }

    final protoVer = info != null ? _parseHexVerByte(info.protoVer) : 0x11;
    if (protoVer >= 0x11) {
      final tvMv = await session.queryParam(kParamTargetVoutMv);
      await Future.delayed(const Duration(milliseconds: 25));
      final tiMa = await session.queryParam(kParamTargetIoutMa);
      await Future.delayed(const Duration(milliseconds: 25));
      final fanPacked = await session.queryParam(kParamFanState);
      if (!ref.mounted || !state.status.connected) return;

      ref.read(controlDraftProvider.notifier).syncFromDevice(
            targetV: tvMv != null ? tvMv / 1000.0 : null,
            targetI: tiMa != null ? tiMa / 1000.0 : null,
            fanManual: fanPacked != null ? ((fanPacked & 0x100) != 0) : null,
            fanDuty: fanPacked != null ? (fanPacked & 0xFF) : null,
            forceOverwriteDraft: forceOverwriteDraft,
          );
      _log(
        '已从下位机同步运行参数与目标值'
        '${tvMv != null ? ' (V=${(tvMv / 1000.0).toStringAsFixed(2)}V' : ''}'
        '${tiMa != null ? ', I=${(tiMa / 1000.0).toStringAsFixed(2)}A)' : (tvMv != null ? ')' : '')}',
        LogLevel.ok,
      );
    } else {
      _log(
        '当前固件协议 ${info?.protoVer ?? '未知'} 低于 v1.1，已跳过目标 V/I/风扇回读',
        LogLevel.warn,
      );
    }

    if (enableStreamAfter && ref.mounted && state.status.connected) {
      try {
        await session.sendCmd(kCmdSetStream, [250 & 0xFF, (250 >> 8) & 0xFF]);
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> readBleMtu() async {
    if (!state.status.connected || !_ble.isOpen) {
      throw Exception('请先通过 BLE 蓝牙连接设备');
    }
    final mtu = _ble.currentMtu;
    final maxPayload = math.max(20, mtu - 3);
    final chunk = state.status.bleTxChunk.clamp(20, maxPayload);
    _ble.updateChunkLimits(maxPayload: maxPayload, txChunk: chunk);
    state = state.copyWith(
      status: state.status.copyWith(
        bleMtu: mtu,
        bleMaxPayload: maxPayload,
        bleTxChunk: chunk,
      ),
    );
    _log(
      '读取 BLE MTU: ATT_MTU=${mtu}B, 最大载荷=${maxPayload}B, 当前分片=${chunk}B',
      LogLevel.ok,
    );
    return {
      'ble_mtu': mtu,
      'ble_max_payload': maxPayload,
      'ble_tx_chunk': chunk,
    };
  }

  Future<Map<String, dynamic>> negotiateBleMtu(int? targetMtu) async {
    if (!state.status.connected || !_ble.isOpen) {
      throw Exception('请先通过 BLE 蓝牙连接设备');
    }

    int negotiatedMtu = _ble.currentMtu;
    if (targetMtu != null) {
      if (targetMtu < 23 || targetMtu > 517) {
        throw Exception('目标 ATT_MTU 需在 23 ~ 517 字节之间');
      }
      negotiatedMtu = await _ble.requestMtu(targetMtu);
    } else if (Platform.isAndroid) {
      negotiatedMtu = await _ble.requestMtu(512);
    }

    if (negotiatedMtu < 23) negotiatedMtu = 23;
    final maxPayload = math.max(20, negotiatedMtu - 3);
    var clamped = false;
    int txChunk;
    if (targetMtu == null) {
      txChunk = maxPayload;
    } else {
      final desiredPayload = math.max(20, targetMtu - 3);
      if (desiredPayload > maxPayload) {
        clamped = true;
        txChunk = maxPayload;
      } else {
        txChunk = desiredPayload;
      }
    }

    _ble.updateChunkLimits(maxPayload: maxPayload, txChunk: txChunk);
    state = state.copyWith(
      status: state.status.copyWith(
        bleMtu: negotiatedMtu,
        bleMaxPayload: maxPayload,
        bleTxChunk: txChunk,
      ),
    );

    if (clamped) {
      _log(
        'MTU 协商完成: 请求 ${targetMtu}B 超出设备上限 ${negotiatedMtu}B，已按最大载荷 ${txChunk}B 分片',
        LogLevel.warn,
      );
    } else {
      _log(
        'MTU 协商/应用完成: 设备 ATT_MTU=${negotiatedMtu}B, 发送分片=${txChunk}B',
        LogLevel.ok,
      );
    }

    return {
      'ble_mtu': negotiatedMtu,
      'ble_max_payload': maxPayload,
      'ble_tx_chunk': txChunk,
      'clamped': clamped,
    };
  }
}

final connectionProvider =
    NotifierProvider<ConnectionNotifier, ConnectionStateData>(
  ConnectionNotifier.new,
);
