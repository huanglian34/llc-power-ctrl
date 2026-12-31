import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' hide LogLevel;
import 'package:permission_handler/permission_handler.dart';

import '../../core/protocol.dart';
import '../../models/power_models.dart';
import 'power_transport.dart';

class BleConnectResult {
  final int mtu;
  final int maxPayload;
  final String notifyUuid;
  final String writeUuid;
  final bool writeWithoutResponse;
  final String deviceName;

  const BleConnectResult({
    required this.mtu,
    required this.maxPayload,
    required this.notifyUuid,
    required this.writeUuid,
    required this.writeWithoutResponse,
    required this.deviceName,
  });
}

/// BLE CH9141 transparent UART transport.
class BleCh9141Transport implements PowerTransport {
  static const MethodChannel _deviceChannel =
      MethodChannel('com.llcpower.llc_power_app/device');
  static int? _cachedSdkInt;

  final Map<String, BluetoothDevice> _scannedDeviceMap = {};
  final Map<String, String> _knownNameMap = {};

  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _writeChar;
  bool _writeWithoutResponse = true;
  int _txChunk = 20;
  int _maxPayload = 20;

  StreamSubscription<List<int>>? _notifySub;
  StreamSubscription<BluetoothConnectionState>? _connStateSub;
  StreamSubscription<int>? _mtuSub;

  // Simple async mutex for serialized BLE GATT writes
  Future<void> _bleWriteChain = Future<void>.value();

  @override
  bool get isOpen => _connectedDevice != null && _writeChar != null;

  int get currentMtu {
    final dev = _connectedDevice;
    if (dev == null) return 23;
    return dev.mtuNow >= 23 ? dev.mtuNow : 23;
  }

  void updateChunkLimits({required int maxPayload, required int txChunk}) {
    _maxPayload = math.max(20, maxPayload);
    _txChunk = txChunk.clamp(20, _maxPayload);
  }

  Future<int> _androidSdkInt() async {
    final cached = _cachedSdkInt;
    if (cached != null) return cached;
    try {
      final sdk = await _deviceChannel.invokeMethod<int>('getSdkInt');
      if (sdk != null && sdk > 0) {
        _cachedSdkInt = sdk;
        return sdk;
      }
    } catch (_) {}
    return 31;
  }

  Future<void> ensurePermissions() async {
    if (!Platform.isAndroid) return;

    final sdkInt = await _androidSdkInt();
    if (sdkInt >= 31) {
      // Android 12+ declares BLUETOOTH_SCAN with neverForLocation, so location
      // permission is neither declared for API 31+ nor required to scan.
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();

      final scanPermDenied =
          statuses[Permission.bluetoothScan]?.isPermanentlyDenied ?? false;
      final connPermDenied =
          statuses[Permission.bluetoothConnect]?.isPermanentlyDenied ?? false;
      if (scanPermDenied || connPermDenied) {
        throw Exception('蓝牙权限已被永久拒绝，请在系统设置中授予“附近设备”权限');
      }
      final scanDenied = statuses[Permission.bluetoothScan]?.isDenied ?? false;
      final connDenied =
          statuses[Permission.bluetoothConnect]?.isDenied ?? false;
      if (scanDenied || connDenied) {
        throw Exception('请授予蓝牙扫描与连接权限后再试');
      }
    } else {
      // Android <= 11 requires Location permission + active Location service.
      final locStatus = await Permission.locationWhenInUse.request();
      if (locStatus.isPermanentlyDenied) {
        throw Exception('定位权限已被永久拒绝，请在系统设置中授予位置权限（Android 11 及以下扫描蓝牙必需）');
      }
      if (!locStatus.isGranted) {
        throw Exception('Android 11 及以下扫描蓝牙需要位置权限，请先授权');
      }
      final serviceStatus = await Permission.locationWhenInUse.serviceStatus;
      if (serviceStatus != ServiceStatus.enabled) {
        throw Exception('请先开启系统定位开关（Android 11 及以下扫描蓝牙必需）');
      }
    }

    BluetoothAdapterState adapterState;
    try {
      adapterState = await FlutterBluePlus.adapterState
          .firstWhere((s) => s != BluetoothAdapterState.unknown)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      adapterState = await FlutterBluePlus.adapterState.first;
    }

    if (adapterState == BluetoothAdapterState.off) {
      try {
        await FlutterBluePlus.turnOn();
      } catch (_) {
        throw Exception('手机蓝牙未开启，请先打开系统蓝牙');
      }
    } else if (adapterState == BluetoothAdapterState.unavailable) {
      throw Exception('当前设备不支持蓝牙 BLE');
    }
  }

  Future<List<BleDeviceItem>> scan({
    int timeoutSeconds = 4,
    required void Function(List<BleDeviceItem> devices) onDevicesUpdated,
  }) async {
    await ensurePermissions();

    final Map<String, ScanResult> resultMap = {};
    StreamSubscription<List<ScanResult>>? sub;

    try {
      sub = FlutterBluePlus.scanResults.listen((results) {
        for (final r in results) {
          resultMap[r.device.remoteId.str] = r;
        }
        onDevicesUpdated(_mapScanResults(resultMap));
      });

      await FlutterBluePlus.startScan(
        timeout: Duration(seconds: timeoutSeconds),
        androidScanMode: AndroidScanMode.lowLatency,
      );

      await FlutterBluePlus.isScanning.where((s) => !s).first.timeout(
            Duration(seconds: timeoutSeconds + 2),
            onTimeout: () => false,
          );
    } finally {
      await sub?.cancel();
    }

    final finalList = _mapScanResults(resultMap);
    onDevicesUpdated(finalList);
    return finalList;
  }

  List<BleDeviceItem> _mapScanResults(Map<String, ScanResult> resultMap) {
    final items = <BleDeviceItem>[];
    for (final entry in resultMap.entries) {
      final r = entry.value;
      final dev = r.device;
      final adv = r.advertisementData;
      _scannedDeviceMap[dev.remoteId.str] = dev;

      final localName = adv.advName.trim();
      final platformName = dev.platformName.trim();
      final addrKey = dev.remoteId.str.toLowerCase();
      final freshName = platformName.isNotEmpty
          ? platformName
          : (localName.isNotEmpty ? localName : '');
      if (freshName.isNotEmpty && freshName.toLowerCase() != 'unknown') {
        _knownNameMap[addrKey] = freshName;
      }
      final cachedName = _knownNameMap[addrKey] ?? '';
      final name = freshName.isNotEmpty
          ? freshName
          : (cachedName.isNotEmpty ? cachedName : 'Unknown');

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

    return items;
  }

  Future<BleConnectResult> connect({
    required String address,
    required void Function(List<int> data) onData,
    required void Function(int mtu) onMtuChanged,
    required void Function() onUnexpectedDisconnect,
  }) async {
    await ensurePermissions();
    await close();

    final device =
        _scannedDeviceMap[address] ?? BluetoothDevice.fromId(address);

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

      await notifyChar.setNotifyValue(true);
      _notifySub = notifyChar.onValueReceived.listen((data) {
        if (data.isNotEmpty) {
          onData(data);
        }
      });

      _connectedDevice = device;
      _writeChar = writeChar;
      _writeWithoutResponse = writeWithoutResp;

      final mtu = device.mtuNow >= 23 ? device.mtuNow : 23;
      final maxPayload = math.max(20, mtu - 3);
      _maxPayload = maxPayload;
      _txChunk = maxPayload;

      _mtuSub = device.mtu.listen((m) {
        if (m >= 23) {
          final mp = math.max(20, m - 3);
          _maxPayload = mp;
          _txChunk = _txChunk.clamp(20, mp);
          onMtuChanged(m);
        }
      });

      var disconnectHandled = false;
      _connStateSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            !disconnectHandled &&
            identical(_connectedDevice, device)) {
          disconnectHandled = true;
          unawaited(() async {
            await cleanupRefs();
            onUnexpectedDisconnect();
          }());
        }
      });

      final pName = device.platformName.trim();
      final addrKey = address.toLowerCase();
      if (pName.isNotEmpty && pName.toLowerCase() != 'unknown') {
        _knownNameMap[addrKey] = pName;
      }
      final resolvedName =
          (pName.isNotEmpty && pName.toLowerCase() != 'unknown')
              ? pName
              : (_knownNameMap[addrKey] ?? '');

      return BleConnectResult(
        mtu: mtu,
        maxPayload: maxPayload,
        notifyUuid: notifyChar.uuid.str128.toLowerCase(),
        writeUuid: writeChar.uuid.str128.toLowerCase(),
        writeWithoutResponse: writeWithoutResp,
        deviceName: resolvedName,
      );
    } catch (_) {
      await cleanupRefs();
      rethrow;
    }
  }

  Future<int> requestMtu(int targetMtu) async {
    final dev = _connectedDevice;
    if (dev == null) {
      throw Exception('请先通过 BLE 蓝牙连接设备');
    }
    if (Platform.isAndroid && targetMtu > 23) {
      try {
        return await dev.requestMtu(targetMtu);
      } catch (_) {
        return dev.mtuNow;
      }
    }
    return dev.mtuNow >= 23 ? dev.mtuNow : 23;
  }

  @override
  Future<void> write(List<int> data) async {
    final writeChar = _writeChar;
    if (writeChar == null) {
      throw Exception('BLE 未就绪，无法发送');
    }

    final chunkSize = _txChunk.clamp(20, math.max(20, _maxPayload)).toInt();
    final prev = _bleWriteChain;
    final completer = Completer<void>();
    _bleWriteChain = completer.future;

    try {
      await prev.catchError((_) {});
      for (var i = 0; i < data.length; i += chunkSize) {
        final end = math.min<int>(data.length, i + chunkSize);
        await writeChar
            .write(
              data.sublist(i, end),
              withoutResponse: _writeWithoutResponse,
              timeout: 3,
            )
            .timeout(const Duration(milliseconds: 2500));
      }
    } catch (e) {
      throw Exception('BLE 发送失败: $e');
    } finally {
      completer.complete();
    }
  }

  Future<void> cleanupRefs() async {
    await _notifySub?.cancel();
    _notifySub = null;
    await _connStateSub?.cancel();
    _connStateSub = null;
    await _mtuSub?.cancel();
    _mtuSub = null;
    _writeChar = null;
    _connectedDevice = null;
  }

  @override
  Future<void> close() async {
    final dev = _connectedDevice;
    await cleanupRefs();
    if (dev != null) {
      try {
        await dev.disconnect();
      } catch (_) {}
    }
  }
}
