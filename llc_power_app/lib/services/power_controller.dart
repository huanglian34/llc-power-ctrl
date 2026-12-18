import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' hide LogLevel;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/protocol.dart';
import '../models/power_models.dart';
import 'win_serial_transport.dart';

enum SeedTheme { blue, teal, amber, violet, cyber, shadcn }

enum DisplayFilterMode { off, balanced, steady }

class PowerController extends ChangeNotifier {
  static const _prefDarkKey = 'llc_m3_dark';
  static const _prefSeedKey = 'llc_m3_seed';
  static const _prefSlotsKey = 'llc_custom_slots';
  static const _prefSafeOutputKey = 'llc_safe_output_guard';
  static const _prefDisplayFilterKey = 'llc_display_filter_mode';

  // ======================== Theme & Preferences ========================
  bool _darkMode = false;
  SeedTheme _seedTheme = SeedTheme.blue;
  bool _safeOutputGuard = true;
  DisplayFilterMode _displayFilterMode = DisplayFilterMode.steady;
  bool get darkMode => _darkMode;
  SeedTheme get seedTheme => _seedTheme;
  bool get safeOutputGuard => _safeOutputGuard;
  DisplayFilterMode get displayFilterMode => _displayFilterMode;

  // ======================== Transport State ========================
  bool get isSerialSupported => Platform.isWindows;
  String _transportMode = Platform.isWindows ? 'serial' : 'ble'; // 'serial' | 'ble'
  List<SerialPortItem> _serialPorts = [];
  String _selectedSerialPort = '';
  final WinSerialTransport _serialTransport = WinSerialTransport();

  final Map<String, BluetoothDevice> _scannedDeviceMap = {};
  List<BleDeviceItem> _bleDevices = [];
  String _selectedBleAddress = '';
  bool _scanning = false;
  bool _connecting = false;

  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _writeChar;
  bool _writeWithoutResponse = true;
  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<BluetoothConnectionState>? _connStateSub;
  StreamSubscription<int>? _mtuSub;

  // Simple async mutex for BLE writes
  Future<void> _bleWriteChain = Future<void>.value();

  ConnectionStatus _status = const ConnectionStatus();
  DeviceInfo _deviceInfo = const DeviceInfo();
  TelemetryData _telemetry = const TelemetryData();
  TelemetryData _displayTelemetry = const TelemetryData();
  double? _filtEmaV;
  double? _filtEmaI;
  double? _filtDispV;
  double? _filtDispI;
  int _filtLastDispMs = 0;
  AdcRawData _adcRaw = const AdcRawData();
  final Map<int, int> _paramValues = {
    for (final p in kParams) p.id: p.defaultValue,
  };

  final FrameParser _parser = FrameParser();
  int _txCount = 0;
  int _rxCount = 0;
  int _txBytes = 0;
  int _rxBytes = 0;

  final ListQueue<HistoryPoint> _history = ListQueue<HistoryPoint>();
  final ListQueue<LogEntry> _logs = ListQueue<LogEntry>();
  final ListQueue<RawLogEntry> _rawLogs = ListQueue<RawLogEntry>();
  List<CustomSlot> _customSlots = List<CustomSlot>.from(kDefaultCustomSlots);

  // ACK & ADC waiters
  final Map<int, Completer<int>> _ackWaiters = {};
  Completer<void>? _adcWaiter;

  // Coalesce high-frequency RX notifications to avoid redundant frame rebuilds
  Timer? _rxNotifyTimer;
  List<LogEntry>? _logsCache;
  List<RawLogEntry>? _rawLogsCache;

  // Sweep engine
  SweepState _sweepState = const SweepState();
  bool _sweepCancelled = false;

  // ======================== Getters ========================
  String get transportMode => _transportMode;
  List<SerialPortItem> get serialPorts => _serialPorts;
  String get selectedSerialPort => _selectedSerialPort;
  List<BleDeviceItem> get bleDevices => _bleDevices;
  String get selectedBleAddress => _selectedBleAddress;
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  ConnectionStatus get status => _status;
  DeviceInfo get deviceInfo => _deviceInfo;
  TelemetryData get telemetry => _telemetry;
  TelemetryData get displayTelemetry =>
      _displayFilterMode == DisplayFilterMode.off
          ? _telemetry
          : _displayTelemetry;
  AdcRawData get adcRaw => _adcRaw;
  Map<int, int> get paramValues => Map.unmodifiable(_paramValues);
  CommStats get stats => CommStats(
        txCount: _txCount,
        rxCount: _rxCount,
        txBytes: _txBytes,
        rxBytes: _rxBytes,
        crcErrors: _parser.crcErrors,
      );
  List<HistoryPoint> get history => _history.toList(growable: false);
  List<LogEntry> get logs => _logsCache ??= _logs.toList(growable: false);
  List<RawLogEntry> get rawLogs =>
      _rawLogsCache ??= _rawLogs.toList(growable: false);
  List<CustomSlot> get customSlots => List.unmodifiable(_customSlots);
  SweepState get sweepState => _sweepState;

  void _scheduleRxNotify() {
    if (_rxNotifyTimer?.isActive ?? false) return;
    _rxNotifyTimer = Timer(const Duration(milliseconds: 50), () {
      notifyListeners();
    });
  }

  PowerController({bool autoInit = true}) {
    if (autoInit) {
      _loadPrefs();
      if (isSerialSupported) {
        refreshSerialPorts();
      }
    }
  }

  // ======================== Preferences ========================
  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _darkMode = prefs.getBool(_prefDarkKey) ?? false;
      _safeOutputGuard = prefs.getBool(_prefSafeOutputKey) ?? true;
      final filterName = prefs.getString(_prefDisplayFilterKey) ?? 'steady';
      _displayFilterMode = DisplayFilterMode.values.firstWhere(
        (e) => e.name == filterName,
        orElse: () => DisplayFilterMode.steady,
      );
      final seedName = prefs.getString(_prefSeedKey) ?? 'blue';
      _seedTheme = SeedTheme.values.firstWhere(
        (e) => e.name == seedName,
        orElse: () => SeedTheme.blue,
      );
      final rawSlots = prefs.getString(_prefSlotsKey);
      if (rawSlots != null && rawSlots.isNotEmpty) {
        final decoded = CustomSlot.decodeList(rawSlots);
        if (decoded.isNotEmpty) {
          _customSlots = decoded;
        }
      }
      notifyListeners();
    } catch (_) {
      // ignore
    }
  }

  Future<void> toggleDarkMode() async {
    _darkMode = !_darkMode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefDarkKey, _darkMode);
    } catch (_) {}
  }

  Future<void> toggleSafeOutputGuard() async {
    _safeOutputGuard = !_safeOutputGuard;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefSafeOutputKey, _safeOutputGuard);
    } catch (_) {}
  }

  Future<void> setDisplayFilterMode(DisplayFilterMode mode) async {
    _displayFilterMode = mode;
    _resetDisplayFilter();
    if (_telemetry.vout != null || _telemetry.iout != null) {
      _updateDisplayTelemetry(_telemetry);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefDisplayFilterKey, mode.name);
    } catch (_) {}
  }

  void _resetDisplayFilter() {
    _filtEmaV = null;
    _filtEmaI = null;
    _filtDispV = null;
    _filtDispI = null;
    _filtLastDispMs = 0;
  }

  void _updateDisplayTelemetry(TelemetryData raw) {
    if (_displayFilterMode == DisplayFilterMode.off) {
      _displayTelemetry = raw;
      return;
    }

    final isSteady = _displayFilterMode == DisplayFilterMode.steady;
    final alpha = isSteady ? 0.15 : 0.25;
    final jumpV = isSteady ? 0.80 : 0.50;
    final jumpI = isSteady ? 0.40 : 0.30;
    final deadbandV = isSteady ? 0.05 : 0.03;
    final deadbandI = isSteady ? 0.03 : 0.02;
    final holdMs = isSteady ? 450 : 300;

    final rawV = raw.vout;
    final rawI = raw.iout;
    var jumped = false;

    if (rawV != null) {
      if (_filtEmaV == null || (rawV - _filtEmaV!).abs() >= jumpV) {
        _filtEmaV = rawV;
        jumped = true;
      } else {
        _filtEmaV = _filtEmaV! + alpha * (rawV - _filtEmaV!);
      }
    } else {
      _filtEmaV = null;
      _filtDispV = null;
    }

    if (rawI != null) {
      if (_filtEmaI == null || (rawI - _filtEmaI!).abs() >= jumpI) {
        _filtEmaI = rawI;
        jumped = true;
      } else {
        _filtEmaI = _filtEmaI! + alpha * (rawI - _filtEmaI!);
      }
    } else {
      _filtEmaI = null;
      _filtDispI = null;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final holdElapsed = (nowMs - _filtLastDispMs) >= holdMs;
    if (jumped || _filtDispV == null || _filtDispI == null || holdElapsed) {
      if (_filtEmaV != null &&
          (jumped ||
              _filtDispV == null ||
              (_filtEmaV! - _filtDispV!).abs() >= deadbandV)) {
        _filtDispV = _filtEmaV;
      }
      if (_filtEmaI != null &&
          (jumped ||
              _filtDispI == null ||
              (_filtEmaI! - _filtDispI!).abs() >= deadbandI)) {
        _filtDispI = _filtEmaI;
      }
      _filtLastDispMs = nowMs;
    }

    final dispV = _filtDispV ?? rawV;
    final dispI = _filtDispI ?? rawI;
    final dispP = (dispV != null && dispI != null)
        ? double.parse((dispV * dispI).toStringAsFixed(1))
        : raw.power;

    _displayTelemetry = TelemetryData(
      vout: dispV,
      iout: dispI,
      power: dispP,
      dacCv: raw.dacCv,
      dacCc: raw.dacCc,
      ta: raw.ta,
      tb: raw.tb,
      stateCode: raw.stateCode,
      state: raw.state,
      ccMode: raw.ccMode,
      fanManual: raw.fanManual,
      fan: raw.fan,
      faults: raw.faults,
      flags: raw.flags,
    );
  }

  Future<void> setSeedTheme(SeedTheme seed) async {
    _seedTheme = seed;
    if (seed == SeedTheme.cyber && !_darkMode) {
      _darkMode = true;
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSeedKey, seed.name);
      if (seed == SeedTheme.cyber) {
        await prefs.setBool(_prefDarkKey, true);
      }
    } catch (_) {}
  }

  Future<void> saveCustomSlots(List<CustomSlot> slots) async {
    _customSlots = slots
        .map((s) => CustomSlot(
              name: s.name.trim().isEmpty ? '未命名命令' : s.name.trim(),
              mode: (s.mode == 'FRAME' || s.mode == 'HEX' || s.mode == 'ASCII')
                  ? s.mode
                  : 'FRAME',
              data: s.data,
            ))
        .toList();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefSlotsKey, CustomSlot.encodeList(_customSlots));
    } catch (_) {}
  }

  void selectBleAddress(String address) {
    _selectedBleAddress = address;
    notifyListeners();
  }

  void selectSerialPort(String port) {
    _selectedSerialPort = port;
    notifyListeners();
  }

  Future<void> setTransportMode(String mode) async {
    if (mode != 'serial' && mode != 'ble') return;
    if (mode == 'serial' && !isSerialSupported) return;
    if (_status.connected) {
      await disconnect(silent: true);
    }
    _transportMode = mode;
    notifyListeners();
    if (mode == 'serial') {
      await refreshSerialPorts();
    }
  }

  Future<List<SerialPortItem>> refreshSerialPorts() async {
    if (!isSerialSupported) return const [];
    final ports = await WinSerialTransport.listPorts();
    _serialPorts = ports;
    if (ports.isNotEmpty) {
      if (!ports.any((p) => p.device == _selectedSerialPort)) {
        _selectedSerialPort = ports.first.device;
      }
    } else {
      _selectedSerialPort = '';
    }
    notifyListeners();
    return ports;
  }

  Future<void> connectSerial(String portName, {int baudRate = 115200}) async {
    if (!isSerialSupported) {
      throw Exception('当前平台不支持串口直连，请使用 BLE 蓝牙');
    }
    if (_connecting) return;
    await disconnect(silent: true);

    final dev = portName.split(' - ').first.trim();
    if (dev.isEmpty) throw Exception('请先选择有效的串口');

    _connecting = true;
    _selectedSerialPort = dev;
    notifyListeners();
    _log('正在打开串口 $dev @ $baudRate ...', LogLevel.info);

    try {
      _parser.reset();
      await _serialTransport.open(
        portName: dev,
        baudRate: baudRate,
        onData: _onRawRx,
        onError: (err) {
          _log('串口异常: $err', LogLevel.err);
          disconnect(silent: true);
        },
      );

      _status = ConnectionStatus(
        connected: true,
        mode: 'serial',
        target: dev,
        targetName: dev,
      );
      _connecting = false;
      notifyListeners();
      _log('已打开串口 $dev @ $baudRate', LogLevel.ok);

      await sendCmd(kCmdSetStream, _packU16(250));
      await sendCmd(kCmdSysAction, [kSysActGetInfo]);
    } catch (e) {
      _connecting = false;
      await _serialTransport.close();
      _log('串口打开失败: $e', LogLevel.err);
      notifyListeners();
      rethrow;
    }
  }

  // ======================== Logging ========================
  String _nowTs() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    return '$hh:$mm:$ss.$ms';
  }

  void _log(String msg, [LogLevel level = LogLevel.info]) {
    _logs.addLast(LogEntry(ts: _nowTs(), msg: msg, level: level));
    while (_logs.length > 400) {
      _logs.removeFirst();
    }
    _logsCache = null;
    _scheduleRxNotify();
  }

  void _rawLog(String dir, List<int> raw) {
    _rawLogs.addLast(RawLogEntry(
      ts: _nowTs(),
      dir: dir,
      len: raw.length,
      hex: toHex(raw),
      ascii: bytesToAscii(raw),
    ));
    while (_rawLogs.length > 400) {
      _rawLogs.removeFirst();
    }
    _rawLogsCache = null;
  }

  void clearLogs(String target) {
    if (target == 'raw') {
      _rawLogs.clear();
      _rawLogsCache = null;
    } else {
      _logs.clear();
      _logsCache = null;
    }
    notifyListeners();
  }

  void clearHistory() {
    _history.clear();
    notifyListeners();
  }

  // ======================== Permissions & BLE Scan ========================
  Future<void> _ensureBlePermissions() async {
    if (!Platform.isAndroid) return;

    final statuses = await [
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
      Permission.locationWhenInUse,
    ].request();

    final scanDenied = statuses[Permission.bluetoothScan]?.isDenied ?? false;
    final connDenied = statuses[Permission.bluetoothConnect]?.isDenied ?? false;
    final scanPermDenied =
        statuses[Permission.bluetoothScan]?.isPermanentlyDenied ?? false;
    final connPermDenied =
        statuses[Permission.bluetoothConnect]?.isPermanentlyDenied ?? false;

    if (scanPermDenied || connPermDenied) {
      throw Exception('蓝牙权限已被永久拒绝，请在系统设置中授予附近设备/蓝牙权限');
    }
    if (scanDenied || connDenied) {
      throw Exception('请授予蓝牙扫描与连接权限后再试');
    }

    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      try {
        await FlutterBluePlus.turnOn();
      } catch (_) {
        throw Exception('手机蓝牙未开启，请先打开系统蓝牙');
      }
    }
  }

  Future<List<BleDeviceItem>> scanBle({int timeoutSeconds = 4}) async {
    if (_scanning) return _bleDevices;
    await _ensureBlePermissions();

    _scanning = true;
    notifyListeners();
    _log('正在扫描周围 BLE 蓝牙设备 ($timeoutSeconds 秒)...', LogLevel.info);

    final Map<String, ScanResult> resultMap = {};
    StreamSubscription<List<ScanResult>>? sub;

    try {
      sub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          resultMap[r.device.remoteId.str] = r;
        }
        _updateBleDevicesFromScan(resultMap);
      });

      await FlutterBluePlus.startScan(
        timeout: Duration(seconds: timeoutSeconds),
        androidScanMode: AndroidScanMode.lowLatency,
      );

      // Wait until scanning finishes
      await FlutterBluePlus.isScanning.where((s) => !s).first.timeout(
            Duration(seconds: timeoutSeconds + 2),
            onTimeout: () => false,
          );
    } finally {
      await sub?.cancel();
      _scanning = false;
      notifyListeners();
    }

    _updateBleDevicesFromScan(resultMap);
    if (_bleDevices.isNotEmpty &&
        !_bleDevices.any((d) => d.address == _selectedBleAddress)) {
      _selectedBleAddress = _bleDevices.first.address;
    }
    _log('BLE 扫描完成，发现 ${_bleDevices.length} 个设备', LogLevel.ok);
    notifyListeners();
    return _bleDevices;
  }

  void _updateBleDevicesFromScan(Map<String, ScanResult> resultMap) {
    final items = <BleDeviceItem>[];
    for (final entry in resultMap.entries) {
      final r = entry.value;
      final dev = r.device;
      final adv = r.advertisementData;
      _scannedDeviceMap[dev.remoteId.str] = dev;

      final localName = adv.advName.trim();
      final platformName = dev.platformName.trim();
      final name = platformName.isNotEmpty
          ? platformName
          : (localName.isNotEmpty ? localName : 'Unknown');

      final serviceUuids =
          adv.serviceUuids.map((g) => g.str128.toLowerCase()).toList();
      final shortUuids = serviceUuids.map(shortUuid).toList();

      final mfgList = <BleMfgDataItem>[];
      adv.manufacturerData.forEach((cid, payload) {
        mfgList.add(BleMfgDataItem(
          companyId: '0x${cid.toRadixString(16).padLeft(4, '0').toUpperCase()}',
          hex: toHex(payload),
          ascii: bytesToAscii(payload),
          len: payload.length,
        ));
      });

      final svcDataList = <BleServiceDataItem>[];
      adv.serviceData.forEach((guid, payload) {
        final u = guid.str128.toLowerCase();
        svcDataList.add(BleServiceDataItem(
          uuid: u,
          shortUuid: shortUuid(u),
          hex: toHex(payload),
          ascii: bytesToAscii(payload),
          len: payload.length,
        ));
      });

      final upper = name.toUpperCase();
      final recommended = upper.contains('CH9141') ||
          upper.contains('LLC') ||
          upper.contains('POWER') ||
          upper.contains('BLE') ||
          shortUuids.contains('FFF0');

      items.add(BleDeviceItem(
        name: name,
        localName: localName,
        address: dev.remoteId.str,
        rssi: r.rssi,
        txPower: adv.txPowerLevel,
        serviceUuids: serviceUuids,
        shortUuids: shortUuids,
        manufacturerData: mfgList,
        serviceData: svcDataList,
        recommended: recommended,
      ));
    }

    items.sort((a, b) {
      if (a.recommended != b.recommended) {
        return a.recommended ? -1 : 1;
      }
      return b.rssi.compareTo(a.rssi);
    });

    _bleDevices = items;
    notifyListeners();
  }

  // ======================== BLE Connect / Disconnect ========================
  Future<void> connectBle(String address) async {
    if (_connecting) return;
    await _ensureBlePermissions();
    await disconnect(silent: true);

    _connecting = true;
    _selectedBleAddress = address;
    notifyListeners();

    final device =
        _scannedDeviceMap[address] ?? BluetoothDevice.fromId(address);
    final displayName = _bleDevices
            .where((d) => d.address.toLowerCase() == address.toLowerCase())
            .map((d) => d.name)
            .firstOrNull ??
        address;

    _log('正在连接 BLE 设备 $displayName [$address] ...', LogLevel.info);

    try {
      await device.connect(
        license: License.nonprofit,
        timeout: const Duration(seconds: 10),
        mtu: 247,
      );

      final services = await device.discoverServices();
      BluetoothCharacteristic? notifyChar;
      BluetoothCharacteristic? writeChar;
      var writeWithoutResp = true;
      BluetoothCharacteristic? fallbackNotify;
      BluetoothCharacteristic? fallbackWrite;
      var fallbackWriteWithoutResp = true;

      for (final svc in services) {
        for (final ch in svc.characteristics) {
          final u = ch.uuid.str128.toLowerCase();
          final p = ch.properties;
          final canNotify = p.notify || p.indicate;
          final canWrite = p.write || p.writeWithoutResponse;

          if (u == kCh9141NotifyUuid && canNotify) {
            notifyChar = ch;
          } else if (u == kCh9141WriteUuid && canWrite) {
            writeChar = ch;
            writeWithoutResp = p.writeWithoutResponse;
          } else {
            if (fallbackNotify == null && canNotify) {
              fallbackNotify = ch;
            }
            if (fallbackWrite == null && canWrite) {
              fallbackWrite = ch;
              fallbackWriteWithoutResp = p.writeWithoutResponse;
            }
          }
        }
      }

      notifyChar ??= fallbackNotify;
      if (writeChar == null && fallbackWrite != null) {
        writeChar = fallbackWrite;
        writeWithoutResp = fallbackWriteWithoutResp;
      }

      if (notifyChar == null || writeChar == null) {
        await device.disconnect();
        throw Exception('未找到可用的 BLE Notify/Write 透传特征');
      }

      _parser.reset();
      await notifyChar.setNotifyValue(true);
      _notifySub = notifyChar.onValueReceived.listen((data) {
        if (data.isNotEmpty) {
          _onRawRx(data);
        }
      });

      _connectedDevice = device;
      _writeChar = writeChar;
      _writeWithoutResponse = writeWithoutResp;

      final currentMtu = device.mtuNow >= 23 ? device.mtuNow : 23;
      final maxPayload = math.max(20, currentMtu - 3);

      _status = ConnectionStatus(
        connected: true,
        mode: 'ble',
        target: address,
        targetName: displayName,
        bleMtu: currentMtu,
        bleMaxPayload: maxPayload,
        bleTxChunk: maxPayload,
        bleNotifyUuid: notifyChar.uuid.str128.toLowerCase(),
        bleWriteUuid: writeChar.uuid.str128.toLowerCase(),
      );

      _mtuSub = device.mtu.listen((m) {
        if (m >= 23 && _status.connected) {
          final mp = math.max(20, m - 3);
          _status = _status.copyWith(
            bleMtu: m,
            bleMaxPayload: mp,
            bleTxChunk: _status.bleTxChunk.clamp(20, mp),
          );
          notifyListeners();
        }
      });

      _connStateSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            _status.connected) {
          _handleUnexpectedDisconnect(address);
        }
      });

      _connecting = false;
      notifyListeners();

      _log(
        'BLE 连接成功! Notify=${shortUuid(_status.bleNotifyUuid)} '
        'Write=${shortUuid(_status.bleWriteUuid)} '
        '(noResp=$writeWithoutResp, MTU=$currentMtu B, 载荷=$maxPayload B)',
        LogLevel.ok,
      );

      // Post-connect handshake: enable 250ms stream + query device info
      await sendCmd(kCmdSetStream, _packU16(250));
      await sendCmd(kCmdSysAction, [kSysActGetInfo]);
    } catch (e) {
      _connecting = false;
      await _cleanupBleRefs();
      _log('BLE 连接失败: $e', LogLevel.err);
      notifyListeners();
      rethrow;
    }
  }

  void _handleUnexpectedDisconnect(String address) {
    _sweepCancelled = true;
    _cleanupBleRefs();
    _resetDisplayFilter();
    _status = const ConnectionStatus();
    _log('BLE 设备已断开: $address', LogLevel.err);
    notifyListeners();
  }

  Future<void> _cleanupBleRefs() async {
    await _notifySub?.cancel();
    _notifySub = null;
    await _connStateSub?.cancel();
    _connStateSub = null;
    await _mtuSub?.cancel();
    _mtuSub = null;
    _writeChar = null;
    _connectedDevice = null;
  }

  Future<void> disconnect({bool silent = false}) async {
    final wasConnected = _status.connected;
    _sweepCancelled = true;

    if (_serialTransport.isOpen) {
      try {
        _serialTransport.write(packFrame(kCmdSetStream, _packU16(0)));
      } catch (_) {}
      await _serialTransport.close();
    }

    final dev = _connectedDevice;
    await _cleanupBleRefs();
    if (dev != null) {
      try {
        await dev.disconnect();
      } catch (_) {}
    }
    _status = const ConnectionStatus();
    _resetDisplayFilter();
    if (wasConnected && !silent) {
      _log('连接已断开', LogLevel.info);
    }
    notifyListeners();
  }

  // ======================== BLE MTU Management ========================
  Future<Map<String, dynamic>> readBleMtu() async {
    if (!_status.connected || _connectedDevice == null) {
      throw Exception('请先通过 BLE 蓝牙连接设备');
    }
    final mtu = _connectedDevice!.mtuNow >= 23 ? _connectedDevice!.mtuNow : 23;
    final maxPayload = math.max(20, mtu - 3);
    final chunk = _status.bleTxChunk.clamp(20, maxPayload);
    _status = _status.copyWith(
      bleMtu: mtu,
      bleMaxPayload: maxPayload,
      bleTxChunk: chunk,
    );
    _log(
      '读取 BLE MTU: ATT_MTU=${mtu}B, 最大载荷=${maxPayload}B, 当前分片=${chunk}B',
      LogLevel.ok,
    );
    notifyListeners();
    return {
      'ble_mtu': mtu,
      'ble_max_payload': maxPayload,
      'ble_tx_chunk': chunk,
    };
  }

  Future<Map<String, dynamic>> negotiateBleMtu(int? targetMtu) async {
    if (!_status.connected || _connectedDevice == null) {
      throw Exception('请先通过 BLE 蓝牙连接设备');
    }

    int negotiatedMtu = _connectedDevice!.mtuNow >= 23
        ? _connectedDevice!.mtuNow
        : 23;

    if (targetMtu != null) {
      if (targetMtu < 23 || targetMtu > 517) {
        throw Exception('目标 ATT_MTU 需在 23 ~ 517 字节之间');
      }
      if (Platform.isAndroid && targetMtu > 23) {
        try {
          negotiatedMtu = await _connectedDevice!.requestMtu(targetMtu);
        } catch (_) {
          negotiatedMtu = _connectedDevice!.mtuNow;
        }
      }
    } else if (Platform.isAndroid) {
      try {
        negotiatedMtu = await _connectedDevice!.requestMtu(512);
      } catch (_) {
        negotiatedMtu = _connectedDevice!.mtuNow;
      }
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

    _status = _status.copyWith(
      bleMtu: negotiatedMtu,
      bleMaxPayload: maxPayload,
      bleTxChunk: txChunk,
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
    notifyListeners();

    return {
      'ble_mtu': negotiatedMtu,
      'ble_max_payload': maxPayload,
      'ble_tx_chunk': txChunk,
      'clamped': clamped,
    };
  }

  // ======================== RX Frame Handling ========================
  void _onRawRx(List<int> data) {
    _rxBytes += data.length;
    _rawLog('RX', data);
    final frames = _parser.feed(data);
    for (final f in frames) {
      _rxCount++;
      _handleRxFrame(f.cmd, f.payload);
    }
    _scheduleRxNotify();
  }

  void _handleRxFrame(int cmd, Uint8List payload) {
    if (cmd == kCmdRespTelemetry) {
      final parsed = parseTelemetry(payload);
      if (parsed != null) {
        _telemetry = parsed;
        _updateDisplayTelemetry(parsed);
        if (parsed.vout != null &&
            parsed.iout != null &&
            parsed.power != null) {
          _history.addLast(HistoryPoint(
            t: DateTime.now().millisecondsSinceEpoch,
            ts: _nowTs(),
            vout: parsed.vout!,
            iout: parsed.iout!,
            power: parsed.power!,
            ta: parsed.ta,
            tb: parsed.tb,
            fan: parsed.fan,
          ));
          while (_history.length > 3600) {
            _history.removeFirst();
          }
        }
      }
    } else if (cmd == kCmdRespAck && payload.length == 2) {
      final reqCmd = payload[0];
      final err = payload[1];
      final waiter = _ackWaiters.remove(reqCmd);
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete(err);
      }
      _log(
        'ACK cmd=0x${reqCmd.toRadixString(16).padLeft(2, '0').toUpperCase()} -> ${kErrNames[err] ?? err}',
        err == 0 ? LogLevel.ok : LogLevel.err,
      );
    } else if (cmd == kCmdRespDeviceInfo) {
      final info = parseDeviceInfo(payload);
      if (info != null) {
        _deviceInfo = info;
        _log(
          'INFO: Proto=${info.protoVer} FW=${info.fwVer} '
          'V=[${info.voutMinV.toStringAsFixed(2)}~${info.voutMaxV.toStringAsFixed(2)}V] '
          'Imax=${info.ioutMaxA.toStringAsFixed(2)}A '
          '回采CV=${info.dcvMv}mV CC=${info.dccMv}mV Izero=${info.izero}',
          LogLevel.ok,
        );
      }
    } else if (cmd == kCmdRespParam && payload.length == 5) {
      final bd = ByteData.sublistView(payload);
      final pid = bd.getUint8(0);
      final val = bd.getInt32(1, Endian.little);
      _paramValues[pid] = val;
      _log(
        'PARAM [0x${pid.toRadixString(16).padLeft(2, '0').toUpperCase()}] = $val',
        LogLevel.ok,
      );
    } else if (cmd == kCmdRespAdcRaw) {
      final parsedAdc = parseAdcRaw(payload);
      if (parsedAdc != null) {
        _adcRaw = parsedAdc;
        if (_adcWaiter != null && !_adcWaiter!.isCompleted) {
          _adcWaiter!.complete();
        }
      }
    }
  }

  // ======================== TX & Reliable ACK ========================
  Future<void> sendRaw(List<int> raw) async {
    if (!_status.connected) {
      _log('未连接设备，无法发送', LogLevel.err);
      throw Exception('未连接设备，无法发送');
    }

    if (_status.mode == 'serial') {
      if (!_serialTransport.isOpen) {
        throw Exception('串口未打开');
      }
      _serialTransport.write(raw);
      _txCount++;
      _txBytes += raw.length;
      _rawLog('TX', raw);
      notifyListeners();
      return;
    }

    if (_writeChar == null) {
      _log('BLE 未就绪，无法发送', LogLevel.err);
      throw Exception('BLE 未就绪，无法发送');
    }

    final chunkSize = _status.bleTxChunk
        .clamp(20, math.max(20, _status.bleMaxPayload))
        .toInt();
    final sw = Stopwatch()..start();

    final prev = _bleWriteChain;
    final completer = Completer<void>();
    _bleWriteChain = completer.future;

    try {
      await prev.catchError((_) {});
      for (var i = 0; i < raw.length; i += chunkSize) {
        final end = math.min<int>(raw.length, i + chunkSize);
        await _writeChar!
            .write(
              raw.sublist(i, end),
              withoutResponse: _writeWithoutResponse,
              timeout: 3,
            )
            .timeout(const Duration(milliseconds: 2500));
      }
    } catch (e) {
      _log('BLE 发送失败: $e', LogLevel.err);
      throw Exception('BLE 发送失败: $e');
    } finally {
      completer.complete();
    }

    sw.stop();
    if (sw.elapsedMilliseconds >= 300) {
      _log('BLE 写入耗时较长: ${sw.elapsedMilliseconds} ms', LogLevel.warn);
    }

    _txCount++;
    _txBytes += raw.length;
    _rawLog('TX', raw);
    notifyListeners();
  }

  Future<void> sendCmd(int cmd, [List<int> payload = const []]) async {
    await sendRaw(packFrame(cmd, payload));
  }

  Future<void> sendCmdReliable(
    int cmd, [
    List<int> payload = const [],
    int retries = 2,
    int ackTimeoutMs = 450,
  ]) async {
    final frame = packFrame(cmd, payload);
    for (var attempt = 0; attempt <= retries; attempt++) {
      final completer = Completer<int>();
      _ackWaiters[cmd] = completer;
      try {
        await sendRaw(frame);
        final err =
            await completer.future.timeout(Duration(milliseconds: ackTimeoutMs));
        if (err != 0) {
          final errName = kErrNames[err] ?? '$err';
          throw Exception(
              '下位机拒绝指令 0x${cmd.toRadixString(16).padLeft(2, '0').toUpperCase()}: $errName');
        }
        return;
      } on TimeoutException {
        if (_ackWaiters[cmd] == completer) {
          _ackWaiters.remove(cmd);
        }
        if (attempt < retries) {
          _log(
            '指令 0x${cmd.toRadixString(16).padLeft(2, '0').toUpperCase()} 未收到 ACK，自动重试 (${attempt + 1}/$retries)',
            LogLevel.warn,
          );
        } else {
          _log(
            '指令 0x${cmd.toRadixString(16).padLeft(2, '0').toUpperCase()} 重试 $retries 次后仍未收到下位机 ACK',
            LogLevel.err,
          );
          throw Exception(
              '指令 0x${cmd.toRadixString(16).padLeft(2, '0').toUpperCase()} 下位机无应答 (ACK 超时)');
        }
      }
    }
  }

  Future<void> sendCustom(
    String mode,
    String text, {
    bool appendCrlf = true,
  }) async {
    final s = text.trim();
    if (s.isEmpty) throw Exception('发送内容不能为空');
    final m = mode.toUpperCase();
    if (m == 'ASCII') {
      final bytes = utf8.encode(appendCrlf ? '$s\r\n' : s);
      await sendRaw(bytes);
      return;
    }

    final raw = parseHexBytes(s);
    if (raw == null || raw.isEmpty) {
      throw Exception('非法十六进制内容: $s');
    }
    if (m == 'FRAME') {
      if (raw.length > 1 + kMaxPayload) {
        throw Exception('自动封帧模式下需输入 1~15 字节: CMD [PAYLOAD]');
      }
      await sendRaw(packFrame(raw[0], raw.sublist(1)));
      return;
    }
    if (m == 'HEX') {
      await sendRaw(raw);
      return;
    }
    throw Exception('未知发送模式: $mode');
  }

  // ======================== Business Commands ========================
  List<int> _packU16(int v) => [v & 0xFF, (v >> 8) & 0xFF];

  List<int> _packTwoU16(int a, int b) =>
      [a & 0xFF, (a >> 8) & 0xFF, b & 0xFF, (b >> 8) & 0xFF];

  Future<void> setPower(bool on) =>
      sendCmdReliable(kCmdSetPower, [on ? 1 : 0]);

  Future<void> setVi({double? vout, double? iout}) {
    final v10 =
        vout == null ? 0xFFFF : (vout * 100).round().clamp(0, 65534);
    final i10 =
        iout == null ? 0xFFFF : (iout * 100).round().clamp(0, 65534);
    return sendCmdReliable(kCmdSetViTarget, _packTwoU16(v10, i10));
  }

  Future<void> setDac({double? cv, double? cc}) {
    final cvVal =
        cv == null ? 0xFFFF : (cv * 10000).round().clamp(0, 25000);
    final ccVal =
        cc == null ? 0xFFFF : (cc * 10000).round().clamp(0, 25000);
    return sendCmdReliable(kCmdSetDacRaw, _packTwoU16(cvVal, ccVal));
  }

  Future<void> setFan(bool manual, int duty) {
    final d = duty.clamp(0, 100);
    return sendCmd(kCmdSetFan, [manual ? 1 : 0, manual ? d : 0]);
  }

  Future<void> sysAction(int action) {
    final act = action & 0xFF;
    if (act == 1 || act == 2 || act == 5 || act == 6) {
      final timeout = (act == 5 || act == 6) ? 1200 : 500;
      return sendCmdReliable(kCmdSysAction, [act], 2, timeout);
    }
    return sendCmd(kCmdSysAction, [act]);
  }

  Future<void> setStream(int intervalMs) {
    final ms = intervalMs.clamp(0, 65535);
    return sendCmdReliable(kCmdSetStream, _packU16(ms));
  }

  Future<void> queryTelemetry() => sendCmd(kCmdGetTelemetry);

  Future<void> paramGet(int paramId) =>
      sendCmd(kCmdParamGet, [paramId & 0xFF]);

  Future<void> paramSet(int paramId, int value) {
    final bd = ByteData(5);
    bd.setUint8(0, paramId & 0xFF);
    bd.setInt32(1, value, Endian.little);
    return sendCmdReliable(kCmdParamSet, bd.buffer.asUint8List());
  }

  // ======================== Auto-Sweep Engine ========================
  Future<void> startSweep(SweepConfig cfg) async {
    if (!_status.connected) {
      throw Exception('请先连接设备');
    }
    if (!_telemetry.isStandby) {
      throw Exception('请在 STANDBY 待机态（关闭主输出）下执行自动扫点测试');
    }
    if (_sweepState.running) {
      throw Exception('自动扫点测试正在运行中');
    }

    final chNorm = cfg.channel.toLowerCase();
    if (chNorm != 'cv' && chNorm != 'cc' && chNorm != 'both') {
      throw Exception('通道必须为 cv、cc 或 both');
    }
    if (cfg.startV < 0.0 || cfg.stopV > 2.5 || cfg.stopV <= cfg.startV) {
      throw Exception('电压范围非法，需满足 0.0 <= 起始 < 终止 <= 2.5 V');
    }
    if (cfg.stepV < 0.01 || cfg.stepV > 1.0) {
      throw Exception('步进需在 0.01 ~ 1.00 V 之间');
    }

    final settleMs = cfg.settleMs.clamp(60, 3000);
    final samplesPerPoint = cfg.samplesPerPoint.clamp(1, 10);
    final thresholdMv = cfg.thresholdMv.clamp(0.5, 100.0);

    final voltages = <double>[];
    var v = cfg.startV;
    while (v <= cfg.stopV + 1e-6 && voltages.length < 251) {
      voltages.add(double.parse(math.min(2.5, v).toStringAsFixed(4)));
      v += cfg.stepV;
    }
    if (voltages.isEmpty || (voltages.last - cfg.stopV).abs() > 1e-4) {
      if (voltages.length < 251) {
        voltages.add(double.parse(cfg.stopV.toStringAsFixed(4)));
      }
    }

    final channels = chNorm == 'both' ? ['cv', 'cc'] : [chNorm];
    final plan = <(String, double)>[
      for (final c in channels)
        for (final vv in voltages) (c, vv),
    ];

    final normCfg = SweepConfig(
      channel: chNorm,
      startV: double.parse(cfg.startV.toStringAsFixed(4)),
      stopV: double.parse(cfg.stopV.toStringAsFixed(4)),
      stepV: double.parse(cfg.stepV.toStringAsFixed(4)),
      settleMs: settleMs,
      samplesPerPoint: samplesPerPoint,
      thresholdMv: thresholdMv,
    );

    _sweepCancelled = false;
    _sweepState = SweepState(
      running: true,
      config: normCfg,
      progress: 0,
      total: plan.length,
      currentChannel: channels.first,
      currentSetV: voltages.first,
      results: const [],
      summary: null,
      error: null,
    );
    notifyListeners();

    _log(
      '开始 DAC-ADC 自动扫点测试: 通道=${chNorm.toUpperCase()}, '
      '${normCfg.startV.toStringAsFixed(2)}~${normCfg.stopV.toStringAsFixed(2)}V '
      '(步进 ${normCfg.stepV.toStringAsFixed(2)}V, 共 ${plan.length} 点, 稳定 ${settleMs}ms)',
      LogLevel.info,
    );

    unawaited(_runSweepTask(plan, normCfg));
  }

  void stopSweep() {
    _sweepCancelled = true;
    notifyListeners();
  }

  Future<bool> _sleepCancelable(int ms) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (DateTime.now().isBefore(end)) {
      if (_sweepCancelled || !_status.connected) return false;
      final remaining = end.difference(DateTime.now()).inMilliseconds;
      await Future.delayed(Duration(milliseconds: remaining.clamp(5, 50).toInt()));
    }
    return !_sweepCancelled && _status.connected;
  }

  Future<void> _runSweepTask(
    List<(String, double)> plan,
    SweepConfig cfg,
  ) async {
    final origCv = _telemetry.dacCv;
    final origCc = _telemetry.dacCc;
    final results = <SweepPoint>[];
    String? errMsg;

    try {
      try {
        await paramGet(kParamVddaMv);
        await Future.delayed(const Duration(milliseconds: 60));
      } catch (_) {}

      for (var idx = 0; idx < plan.length; idx++) {
        final (ch, setV) = plan[idx];
        if (_sweepCancelled) {
          errMsg = '测试已手动中止';
          break;
        }
        if (!_status.connected) {
          errMsg = '连接已断开，测试中止';
          break;
        }
        if (!_telemetry.isStandby) {
          errMsg = '检测到设备退出 STANDBY 待机态，测试自动中止';
          break;
        }

        _sweepState = _sweepState.copyWith(
          currentChannel: ch,
          currentSetV: setV,
        );
        notifyListeners();

        if (ch == 'cv') {
          await setDac(cv: setV);
        } else {
          await setDac(cc: setV);
        }

        final isFirstOfCh = idx == 0 || plan[idx - 1].$1 != ch;
        final waitMs =
            cfg.settleMs + (isFirstOfCh ? math.min<int>(400, cfg.settleMs) : 0);
        if (!await _sleepCancelable(waitMs)) {
          errMsg = '测试已中止';
          break;
        }

        final rawList = <int>[];
        for (var s = 0; s < cfg.samplesPerPoint; s++) {
          if (_sweepCancelled || !_status.connected) break;
          _adcWaiter = Completer<void>();
          await sendCmd(kCmdSysAction, [kSysActGetAdcRaw]);
          try {
            await _adcWaiter!.future
                .timeout(const Duration(milliseconds: 500));
          } catch (_) {}
          final val = _adcRaw.byChannel(ch);
          if (val != null) rawList.add(val);
          await Future.delayed(const Duration(milliseconds: 25));
        }

        if (rawList.isEmpty) {
          errMsg = '点 ${setV.toStringAsFixed(3)}V 未收到 ADC 回采帧';
          break;
        }

        final avgRaw = rawList.reduce((a, b) => a + b) / rawList.length;
        final vdda = _paramValues[kParamVddaMv] ?? 3300;
        final measMv =
            double.parse(((avgRaw * vdda) / 4095.0).toStringAsFixed(2));
        final setMv = double.parse((setV * 1000.0).toStringAsFixed(2));
        final errMv = double.parse((measMv - setMv).toStringAsFixed(2));
        final passed = errMv.abs() <= cfg.thresholdMv;

        results.add(SweepPoint(
          idx: idx + 1,
          channel: ch,
          setV: setV,
          setMv: setMv,
          adcRaw: double.parse(avgRaw.toStringAsFixed(1)),
          measMv: measMv,
          errMv: errMv,
          passed: passed,
        ));

        _sweepState = _sweepState.copyWith(
          results: List<SweepPoint>.unmodifiable(results),
          progress: idx + 1,
          summary: computeSweepSummary(results, cfg.thresholdMv),
        );
        notifyListeners();
      }
    } catch (e) {
      errMsg = e.toString();
      _log('自动扫点测试异常: $errMsg', LogLevel.err);
    } finally {
      if (_status.connected && _telemetry.isStandby) {
        try {
          if (origCv != null || origCc != null) {
            await setDac(cv: origCv, cc: origCc);
          }
        } catch (_) {}
      }

      final summary = computeSweepSummary(results, cfg.thresholdMv);
      _sweepState = _sweepState.copyWith(
        running: false,
        results: List<SweepPoint>.unmodifiable(results),
        summary: summary,
        error: errMsg,
        clearError: errMsg == null,
      );
      notifyListeners();

      if (errMsg != null) {
        _log('自动扫点结束 ($errMsg)', LogLevel.warn);
      } else if (summary != null) {
        final verdict = summary.passed ? 'PASS' : 'FAIL';
        _log(
          '自动扫点完成 [$verdict]: ${summary.passCount}/${summary.count} 通过, '
          '最大偏差 ${summary.maxErrMv >= 0 ? '+' : ''}${summary.maxErrMv.toStringAsFixed(2)}mV '
          '@ ${summary.maxErrAtV.toStringAsFixed(2)}V, '
          'RMSE=${summary.rmseMv.toStringAsFixed(2)}mV',
          summary.passed ? LogLevel.ok : LogLevel.warn,
        );
      }
    }
  }

  // ======================== CSV Export ========================
  String exportSweepCsv() {
    final sb = StringBuffer();
    sb.writeln('idx,channel,set_V,set_mV,adc_raw,meas_mV,err_mV,result');
    for (final r in _sweepState.results) {
      sb.writeln(
        '${r.idx},${r.channel.toUpperCase()},'
        '${r.setV.toStringAsFixed(4)},${r.setMv.toStringAsFixed(2)},'
        '${r.adcRaw.toStringAsFixed(1)},${r.measMv.toStringAsFixed(2)},'
        '${r.errMv >= 0 ? '+' : ''}${r.errMv.toStringAsFixed(2)},'
        '${r.passed ? 'PASS' : 'FAIL'}',
      );
    }
    return sb.toString();
  }

  String exportHistoryCsv() {
    final sb = StringBuffer();
    sb.writeln('timestamp_ms,time,vout_V,iout_A,power_W,ta_C,tb_C,fan_pct');
    for (final pt in _history) {
      sb.writeln(
        '${pt.t},${pt.ts},${pt.vout},${pt.iout},${pt.power},'
        '${pt.ta ?? ''},${pt.tb ?? ''},${pt.fan ?? ''}',
      );
    }
    return sb.toString();
  }

  Future<String> shareCsv(String filename, String csvContent) async {
    if (Platform.isWindows) {
      final dir = await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$filename');
      await file.writeAsString(csvContent, encoding: utf8);
      _log('CSV 已导出: ${file.path}', LogLevel.ok);
      return file.path;
    }
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$filename');
    await file.writeAsString(csvContent, encoding: utf8);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/csv')],
        subject: filename,
      ),
    );
    return file.path;
  }

  @override
  void dispose() {
    _rxNotifyTimer?.cancel();
    _sweepCancelled = true;
    _serialTransport.close();
    _cleanupBleRefs();
    super.dispose();
  }
}
