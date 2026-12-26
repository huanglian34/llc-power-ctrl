import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../core/protocol.dart';
import '../../models/power_models.dart';
import '../transports/power_transport.dart';

/// Protocol session handling framing, ACK/ADC waiters, comm stats, and business commands.
class PowerSession {
  PowerTransport? _transport;
  final FrameParser _parser = FrameParser();

  int _txCount = 0;
  int _rxCount = 0;
  int _txBytes = 0;
  int _rxBytes = 0;

  final Map<int, Completer<int>> _ackWaiters = {};
  Completer<void>? _adcWaiter;
  Completer<VoutCalPoint>? _calPtWaiter;

  void Function(String msg, LogLevel level)? onLog;
  void Function(String dir, List<int> raw)? onRawLog;
  void Function(CommStats stats)? onStatsChanged;
  void Function(TelemetryData data)? onTelemetry;
  void Function(DeviceInfo info)? onDeviceInfo;
  void Function(int paramId, int value)? onParamValue;
  void Function(AdcRawData adc)? onAdcRaw;
  void Function(double? vout, double? iout)? onViTargetApplied;

  bool get isAttached => _transport != null && _transport!.isOpen;

  CommStats get stats => CommStats(
        txCount: _txCount,
        rxCount: _rxCount,
        txBytes: _txBytes,
        rxBytes: _rxBytes,
        crcErrors: _parser.crcErrors,
      );

  void attach(PowerTransport transport) {
    _transport = transport;
    _parser.reset();
  }

  void detach() {
    _transport = null;
    for (final waiter in _ackWaiters.values) {
      if (!waiter.isCompleted) {
        waiter.completeError(Exception('连接已断开'));
      }
    }
    _ackWaiters.clear();
    if (_adcWaiter != null && !_adcWaiter!.isCompleted) {
      _adcWaiter!.completeError(Exception('连接已断开'));
    }
    _adcWaiter = null;
    if (_calPtWaiter != null && !_calPtWaiter!.isCompleted) {
      _calPtWaiter!.completeError(Exception('连接已断开'));
    }
    _calPtWaiter = null;
  }

  void handleRawRx(List<int> data) {
    _rxBytes += data.length;
    onRawLog?.call('RX', data);
    final frames = _parser.feed(data);
    for (final f in frames) {
      _rxCount++;
      _handleRxFrame(f.cmd, f.payload);
    }
    onStatsChanged?.call(stats);
  }

  void _handleRxFrame(int cmd, Uint8List payload) {
    if (cmd == kCmdRespTelemetry) {
      final parsed = parseTelemetry(payload);
      if (parsed != null) {
        onTelemetry?.call(parsed);
      }
    } else if (cmd == kCmdRespAck && payload.length == 2) {
      final reqCmd = payload[0];
      final err = payload[1];
      final waiter = _ackWaiters.remove(reqCmd);
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete(err);
      }
      onLog?.call(
        'ACK cmd=0x${reqCmd.toRadixString(16).padLeft(2, '0').toUpperCase()} -> ${kErrNames[err] ?? err}',
        err == 0 ? LogLevel.ok : LogLevel.err,
      );
    } else if (cmd == kCmdRespDeviceInfo) {
      final info = parseDeviceInfo(payload);
      if (info != null) {
        onDeviceInfo?.call(info);
        onLog?.call(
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
      onParamValue?.call(pid, val);
      onLog?.call(
        'PARAM [0x${pid.toRadixString(16).padLeft(2, '0').toUpperCase()}] = $val',
        LogLevel.ok,
      );
    } else if (cmd == kCmdRespAdcRaw) {
      final parsedAdc = parseAdcRaw(payload);
      if (parsedAdc != null) {
        onAdcRaw?.call(parsedAdc);
        if (_adcWaiter != null && !_adcWaiter!.isCompleted) {
          _adcWaiter!.complete();
        }
      }
    } else if (cmd == kCmdRespCalPt) {
      final pt = parseVoutCalPoint(payload);
      if (pt != null) {
        if (_calPtWaiter != null && !_calPtWaiter!.isCompleted) {
          _calPtWaiter!.complete(pt);
        }
        onLog?.call(
          'CAL_PT [${pt.idx}/${pt.count}]: Vout=${pt.voutV.toStringAsFixed(3)}V DAC=${pt.dacV.toStringAsFixed(4)}V ADC=${pt.adcRaw}',
          LogLevel.ok,
        );
      }
    }
  }

  Future<void> waitNextAdcRaw({Duration timeout = const Duration(milliseconds: 500)}) async {
    _adcWaiter = Completer<void>();
    await sendCmd(kCmdSysAction, [kSysActGetAdcRaw]);
    try {
      await _adcWaiter!.future.timeout(timeout);
    } catch (_) {}
  }

  Future<void> sendRaw(List<int> raw) async {
    final transport = _transport;
    if (transport == null || !transport.isOpen) {
      onLog?.call('未连接设备，无法发送', LogLevel.err);
      throw Exception('未连接设备，无法发送');
    }

    final sw = Stopwatch()..start();
    try {
      await transport.write(raw);
    } catch (e) {
      onLog?.call('$e', LogLevel.err);
      rethrow;
    }
    sw.stop();
    if (sw.elapsedMilliseconds >= 300) {
      onLog?.call('写入耗时较长: ${sw.elapsedMilliseconds} ms', LogLevel.warn);
    }

    _txCount++;
    _txBytes += raw.length;
    onRawLog?.call('TX', raw);
    onStatsChanged?.call(stats);
  }

  Future<void> sendCmd(int cmd, [List<int> payload = const []]) =>
      sendRaw(packFrame(cmd, payload));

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
          onLog?.call(
            '指令 0x${cmd.toRadixString(16).padLeft(2, '0').toUpperCase()} 未收到 ACK，自动重试 (${attempt + 1}/$retries)',
            LogLevel.warn,
          );
        } else {
          onLog?.call(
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

  Future<void> setVi({double? vout, double? iout}) async {
    final v10 =
        vout == null ? 0xFFFF : (vout * 100).round().clamp(0, 65534);
    final i10 =
        iout == null ? 0xFFFF : (iout * 100).round().clamp(0, 65534);
    await sendCmdReliable(kCmdSetViTarget, _packTwoU16(v10, i10));
    onViTargetApplied?.call(
      vout == null ? null : v10 / 100.0,
      iout == null ? null : i10 / 100.0,
    );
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

  Future<void> setVoutCalPoint({
    required int idx,
    required int count,
    required int voutMv,
    required int dac01Mv,
    int adcRaw = 0,
  }) {
    final bd = ByteData(10);
    bd.setUint8(0, idx & 0xFF);
    bd.setUint8(1, count & 0xFF);
    bd.setUint32(2, voutMv, Endian.little);
    bd.setUint16(6, dac01Mv, Endian.little);
    bd.setUint16(8, adcRaw, Endian.little);
    return sendCmdReliable(kCmdCalPtSet, bd.buffer.asUint8List());
  }

  Future<void> clearVoutCalTable() =>
      setVoutCalPoint(idx: 0, count: 0, voutMv: 0, dac01Mv: 0, adcRaw: 0);

  Future<VoutCalPoint> getVoutCalPoint(
    int idx, {
    int retries = 2,
    int timeoutMs = 600,
  }) async {
    for (var attempt = 0; attempt <= retries; attempt++) {
      final completer = Completer<VoutCalPoint>();
      _calPtWaiter = completer;
      try {
        await sendCmd(kCmdCalPtGet, [idx & 0xFF]);
        return await completer.future.timeout(Duration(milliseconds: timeoutMs));
      } on TimeoutException {
        if (_calPtWaiter == completer) {
          _calPtWaiter = null;
        }
        if (attempt >= retries) {
          throw Exception('读取校准表第 $idx 项超时');
        }
      }
    }
    throw Exception('读取校准表第 $idx 项失败');
  }

  Future<List<VoutCalPoint>> readAllVoutCalPoints() async {
    final first = await getVoutCalPoint(0);
    if (first.count == 0) {
      return const [];
    }
    final list = <VoutCalPoint>[first];
    for (var i = 1; i < first.count && i < kVoutCalMaxPoints; i++) {
      await Future.delayed(const Duration(milliseconds: 30));
      list.add(await getVoutCalPoint(i));
    }
    return list;
  }
}
