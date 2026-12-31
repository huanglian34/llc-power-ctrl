import 'dart:math' as math;
import 'dart:typed_data';
import '../models/power_models.dart';

// ======================== 协议与 BLE 常量 ========================
const int kSof0 = 0xAA;
const int kSof1 = 0x55;
const int kMaxPayload = 14;

const int kCmdGetTelemetry = 0x01;
const int kCmdSetPower = 0x02;
const int kCmdSetDacRaw = 0x03;
const int kCmdSetViTarget = 0x04;
const int kCmdSetFan = 0x05;
const int kCmdSysAction = 0x06;
const int kCmdSetStream = 0x07;
const int kCmdParamGet = 0x08;
const int kCmdParamSet = 0x09;
const int kCmdCalPtSet = 0x0A;
const int kCmdCalPtGet = 0x0B;

const int kCmdRespTelemetry = 0x81;
const int kCmdRespAck = 0x82;
const int kCmdRespDeviceInfo = 0x83;
const int kCmdRespParam = 0x84;
const int kCmdRespAdcRaw = 0x85;
const int kCmdRespCalPt = 0x86;

const int kVoutCalMaxPoints = 16;

const int kSysActClearFault = 0x01;
const int kSysActCalZero = 0x02;
const int kSysActGetInfo = 0x03;
const int kSysActGetAdcRaw = 0x04;
const int kSysActSaveCalib = 0x05;
const int kSysActResetCalib = 0x06;
const int kSysActSaveUserCfg = 0x07;
const int kSysActResetUserCfg = 0x08;

const int kParamOvpLimitMv = 0x01;
const int kParamOcpLimitMa = 0x02;
const int kParamOtpLimit01C = 0x03;
const int kParamIsenseMvPerA = 0x04;
const int kParamVddaMv = 0x05;
const int kParamDacCvGain = 0x06;
const int kParamDacCvOffset = 0x07;
const int kParamDacCcGain = 0x08;
const int kParamDacCcOffset = 0x09;
const int kParamTargetVoutMv = 0x0A;
const int kParamTargetIoutMa = 0x0B;
const int kParamFanState = 0x0C;

const String kCh9141NotifyUuid = '0000fff1-0000-1000-8000-00805f9b34fb';
const String kCh9141WriteUuid = '0000fff2-0000-1000-8000-00805f9b34fb';

const Map<int, String> kErrNames = {
  0: 'OK',
  1: 'CRC_ERR',
  2: 'UNKNOWN_CMD',
  3: 'BAD_PARAM',
  4: 'FAULT_LOCK',
  5: 'NOT_STANDBY',
};

const Map<int, String> kStateNames = {
  0: 'STANDBY',
  1: 'SOFTSTART',
  2: 'RUNNING',
  3: 'FAULT',
};

const List<ParamDef> kParams = [
  ParamDef(id: 0x01, name: 'OVP 过压阈值 (mV)', defaultValue: 80000, unit: 'mV'),
  ParamDef(id: 0x02, name: 'OCP 过流阈值 (mA)', defaultValue: 28000, unit: 'mA'),
  ParamDef(id: 0x03, name: 'OTP 过温阈值 (0.1°C)', defaultValue: 850, unit: '0.1°C'),
  ParamDef(id: 0x04, name: '电流灵敏度 (mV/A)', defaultValue: 100, unit: 'mV/A'),
  ParamDef(id: 0x05, name: 'ADC VDDA 标定 (mV)', defaultValue: 3300, unit: 'mV'),
  ParamDef(id: 0x06, name: 'DAC_CV 增益 (x10000)', defaultValue: 10000, unit: ''),
  ParamDef(id: 0x07, name: 'DAC_CV 零偏 (0.1mV)', defaultValue: 0, unit: '0.1mV'),
  ParamDef(id: 0x08, name: 'DAC_CC 增益 (x10000)', defaultValue: 10000, unit: ''),
  ParamDef(id: 0x09, name: 'DAC_CC 零偏 (0.1mV)', defaultValue: 0, unit: '0.1mV'),
];

const List<double> kDefaultVoltagePresets = [42.0, 48.0, 54.0, 60.0, 72.0];
const List<double> kDefaultCurrentPresets = [2.0, 5.0, 10.0, 15.0, 20.0];

const List<CustomSlot> kDefaultCustomSlots = [
  CustomSlot(name: '设电压 48.0V', mode: 'FRAME', data: '04 C0 12 FF FF'),
  CustomSlot(name: '设限流 5.0A', mode: 'FRAME', data: '04 FF FF F4 01'),
  CustomSlot(name: '设 DAC_CV=1.5V', mode: 'FRAME', data: '03 98 3A FF FF'),
  CustomSlot(name: '查 OVP 参数', mode: 'FRAME', data: '08 01'),
  CustomSlot(name: 'BLE AT 测试', mode: 'ASCII', data: 'AT'),
  CustomSlot(name: '原始 Hex 查遥测', mode: 'HEX', data: 'AA 55 00 01 C0 70'),
];

// ======================== CRC16 & 封帧 ========================

int crc16Modbus(List<int> data, [int start = 0, int? end]) {
  final stop = end ?? data.length;
  var crc = 0xFFFF;
  for (var i = start; i < stop; i++) {
    crc ^= (data[i] & 0xFF);
    for (var b = 0; b < 8; b++) {
      if ((crc & 1) != 0) {
        crc = (crc >> 1) ^ 0xA001;
      } else {
        crc >>= 1;
      }
    }
  }
  return crc & 0xFFFF;
}

Uint8List packFrame(int cmd, [List<int> payload = const []]) {
  if (payload.length > kMaxPayload) {
    throw ArgumentError('Payload exceeds $kMaxPayload bytes');
  }
  final total = 6 + payload.length;
  final out = Uint8List(total);
  out[0] = kSof0;
  out[1] = kSof1;
  out[2] = payload.length;
  out[3] = cmd & 0xFF;
  for (var i = 0; i < payload.length; i++) {
    out[4 + i] = payload[i] & 0xFF;
  }
  final crc = crc16Modbus(out, 2, 4 + payload.length);
  out[4 + payload.length] = crc & 0xFF;
  out[5 + payload.length] = (crc >> 8) & 0xFF;
  return out;
}

class ParsedFrame {
  final int cmd;
  final Uint8List payload;

  const ParsedFrame(this.cmd, this.payload);
}

class FrameParser {
  final List<int> _buf = <int>[];
  int crcErrors = 0;

  void reset() {
    _buf.clear();
  }

  List<ParsedFrame> feed(List<int> data) {
    final frames = <ParsedFrame>[];
    _buf.addAll(data);

    while (_buf.length >= 6) {
      if (_buf[0] != kSof0) {
        _buf.removeAt(0);
        continue;
      }
      if (_buf[1] != kSof1) {
        _buf.removeAt(0);
        continue;
      }

      final plen = _buf[2];
      if (plen > kMaxPayload) {
        _buf.removeRange(0, 2);
        continue;
      }

      final total = 6 + plen;
      if (_buf.length < total) {
        break;
      }

      final calcCrc = crc16Modbus(_buf, 2, 4 + plen);
      final rxCrc = (_buf[4 + plen] & 0xFF) | ((_buf[5 + plen] & 0xFF) << 8);
      if (calcCrc == rxCrc) {
        final cmd = _buf[3] & 0xFF;
        final payload = Uint8List.fromList(_buf.sublist(4, 4 + plen));
        frames.add(ParsedFrame(cmd, payload));
        _buf.removeRange(0, total);
      } else {
        crcErrors++;
        _buf.removeRange(0, 2);
      }
    }
    return frames;
  }
}

// ======================== 协议解码 ========================

double _roundTo(double v, int digits) {
  final f = math.pow(10, digits).toDouble();
  return (v * f).roundToDouble() / f;
}

TelemetryData? parseTelemetry(Uint8List payload) {
  if (payload.length != 14) return null;
  final bd = ByteData.sublistView(payload);
  final v10 = bd.getUint16(0, Endian.little);
  final i10 = bd.getUint16(2, Endian.little);
  final dcv = bd.getUint16(4, Endian.little);
  final dcc = bd.getUint16(6, Endian.little);
  final taRaw = bd.getInt16(8, Endian.little);
  final tbRaw = bd.getInt16(10, Endian.little);
  final flags = bd.getUint8(12);
  final fan = bd.getUint8(13);

  final vout = _roundTo(v10 / 100.0, 2);
  final iout = _roundTo(i10 / 100.0, 2);
  final power = _roundTo(vout * iout, 2);
  final stateCode = flags & 0x03;

  final faults = <String>[];
  if ((flags & 0x04) != 0) faults.add('OVP');
  if ((flags & 0x08) != 0) faults.add('OCP');
  if ((flags & 0x10) != 0) faults.add('OTP');

  return TelemetryData(
    vout: vout,
    iout: iout,
    power: power,
    dacCv: _roundTo(dcv / 10000.0, 4),
    dacCc: _roundTo(dcc / 10000.0, 4),
    ta: taRaw == -999 ? null : _roundTo(taRaw / 10.0, 1),
    tb: tbRaw == -999 ? null : _roundTo(tbRaw / 10.0, 1),
    stateCode: stateCode,
    state: kStateNames[stateCode] ?? 'UNKNOWN',
    ccMode: (flags & 0x40) != 0,
    fanManual: (flags & 0x20) != 0,
    fan: fan,
    faults: faults,
    flags: flags,
  );
}

DeviceInfo? parseDeviceInfo(Uint8List payload) {
  if (payload.length != 14) return null;
  final bd = ByteData.sublistView(payload);
  final pver = bd.getUint8(0);
  final fver = bd.getUint8(1);
  final vmin = bd.getUint16(2, Endian.little);
  final vmax = bd.getUint16(4, Endian.little);
  final imax = bd.getUint16(6, Endian.little);
  final dcvM = bd.getUint16(8, Endian.little);
  final dccM = bd.getUint16(10, Endian.little);
  final izero = bd.getUint16(12, Endian.little);

  return DeviceInfo(
    protoVer: '0x${pver.toRadixString(16).padLeft(2, '0').toUpperCase()}',
    fwVer: '0x${fver.toRadixString(16).padLeft(2, '0').toUpperCase()}',
    voutMinV: _roundTo(vmin / 100.0, 2),
    voutMaxV: _roundTo(vmax / 100.0, 2),
    ioutMaxA: _roundTo(imax / 100.0, 2),
    dcvMv: dcvM,
    dccMv: dccM,
    izero: izero,
  );
}

AdcRawData? parseAdcRaw(Uint8List payload) {
  if (payload.length != 12) return null;
  final bd = ByteData.sublistView(payload);
  return AdcRawData(
    vout: bd.getUint16(0, Endian.little),
    dacCv: bd.getUint16(2, Endian.little),
    iout: bd.getUint16(4, Endian.little),
    dacCc: bd.getUint16(6, Endian.little),
    tempA: bd.getUint16(8, Endian.little),
    tempB: bd.getUint16(10, Endian.little),
  );
}

VoutCalPoint? parseVoutCalPoint(Uint8List payload) {
  if (payload.length != 8 && payload.length != 10) return null;
  final bd = ByteData.sublistView(payload);
  return VoutCalPoint(
    idx: bd.getUint8(0),
    count: bd.getUint8(1),
    voutMv: bd.getUint32(2, Endian.little),
    dac01Mv: bd.getUint16(6, Endian.little),
    adcRaw: payload.length >= 10 ? bd.getUint16(8, Endian.little) : 0,
  );
}

class VoutCalValidation {
  final bool valid;
  final String? error;
  final List<double> segmentSlopes;

  const VoutCalValidation({
    required this.valid,
    this.error,
    this.segmentSlopes = const [],
  });
}

VoutCalValidation validateVoutCalPoints(List<VoutCalPoint> pts) {
  if (pts.length < 2) {
    return const VoutCalValidation(valid: false, error: '至少需要 2 个校准点');
  }
  if (pts.length > kVoutCalMaxPoints) {
    return const VoutCalValidation(
        valid: false, error: '校准点数量不能超过 $kVoutCalMaxPoints 个');
  }

  var hasAdcAny = false;
  var hasAdcAll = true;
  for (var i = 0; i < pts.length; i++) {
    final p = pts[i];
    if (p.voutMv < 30000 || p.voutMv > 80000) {
      return VoutCalValidation(
          valid: false, error: '第 ${i + 1} 点实测电压越界 (需在 30.0 ~ 80.0 V)');
    }
    if (p.dac01Mv < 0 || p.dac01Mv > 25000) {
      return VoutCalValidation(
          valid: false, error: '第 ${i + 1} 点 DAC_CV 越界 (需在 0 ~ 2.5 V)');
    }
    if (p.adcRaw < 0 || p.adcRaw > 4095) {
      return VoutCalValidation(
          valid: false, error: '第 ${i + 1} 点 ADC 原始值越界 (需在 0 ~ 4095)');
    }
    if (p.adcRaw > 0) {
      hasAdcAny = true;
    } else {
      hasAdcAll = false;
    }
  }
  if (hasAdcAny && !hasAdcAll) {
    return const VoutCalValidation(
        valid: false, error: '部分挡位未采到 ADC 原始值，请逐挡点击「输出」重新采集');
  }

  final slopes = <double>[];
  for (var i = 0; i < pts.length - 1; i++) {
    final p0 = pts[i];
    final p1 = pts[i + 1];
    final dvMv = p1.voutMv - p0.voutMv;
    if (dvMv < 500) {
      return VoutCalValidation(
        valid: false,
        error: '第 ${i + 1} → ${i + 2} 点电压需严格递增且间隔 ≥ 0.5V',
        segmentSlopes: slopes,
      );
    }
    final dd01Mv = p0.dac01Mv - p1.dac01Mv;
    if (dd01Mv <= 0) {
      return VoutCalValidation(
        valid: false,
        error: '第 ${i + 1} → ${i + 2} 点 DAC_CV 需严格递减 (反相控制)',
        segmentSlopes: slopes,
      );
    }
    if (hasAdcAll && p1.adcRaw <= p0.adcRaw) {
      return VoutCalValidation(
        valid: false,
        error: '第 ${i + 1} → ${i + 2} 点 ADC 原始值未递增 (${p0.adcRaw} → ${p1.adcRaw})，请确认输出已开启后再点「输出」',
        segmentSlopes: slopes,
      );
    }
    final slope = (dvMv * 10.0) / dd01Mv; // V/V
    slopes.add(slope);
    if (slope < 9.0 || slope > 21.0) {
      return VoutCalValidation(
        valid: false,
        error:
            '第 ${i + 1} → ${i + 2} 段斜率异常 (${slope.toStringAsFixed(2)} V/V，允许 9.0~21.0)，请核对万用表读数',
        segmentSlopes: slopes,
      );
    }
  }

  return VoutCalValidation(valid: true, segmentSlopes: slopes);
}

// ======================== VOUT/IOUT -> DAC 换算公式 ========================

double calcDacCvFromVout(
  double voutV, {
  double? voutMinV,
  double? voutMaxV,
}) {
  // 与下位机 power_ctrl.h 完全一致 (R121=100k, R129=6.8k, R128=6.2k):
  // VOUT = 79.603 - 16.1323 * V_DAC_CV (39.272V ~ 79.603V)
  // 若已读取下位机 DeviceInfo 量程且与默认值不同，则按上报量程线性适配 (2.5V <-> 0.0V)
  final useCustomRange = voutMinV != null &&
      voutMaxV != null &&
      voutMaxV > voutMinV + 1.0 &&
      ((voutMaxV - 77.00).abs() > 0.05 || (voutMinV - 39.27).abs() > 0.05);

  if (useCustomRange) {
    final clamped = voutV.clamp(voutMinV, voutMaxV);
    final dacV = ((voutMaxV - clamped) / (voutMaxV - voutMinV)) * 2.5;
    return dacV.clamp(0.0, 2.5);
  }

  final voutMv = (voutV * 1000).round().clamp(39272, 77000);
  final diffMv = 79603 - voutMv;
  final dac01Mv =
      ((diffMv * 100000 + (161323 ~/ 2)) ~/ 161323).clamp(0, 25000);
  return dac01Mv / 10000.0;
}

double calcDacCcFromIout(double ioutA, int isenseMvPerA) {
  final ioutMa = (ioutA * 1000).round().clamp(0, 50000);
  final iref01Mv = math.min(30000, (ioutMa * isenseMvPerA + 50) ~/ 100);
  final dac01Mv = iref01Mv > 177
      ? (((iref01Mv - 177) * 10000 + (9912 ~/ 2)) ~/ 9912).clamp(0, 25000)
      : 0;
  return dac01Mv / 10000.0;
}

// ======================== 扫点统计与最小二乘拟合 ========================

SweepSummary? computeSweepSummary(List<SweepPoint> results, double thresholdMv) {
  if (results.isEmpty) return null;
  var maxIdx = 0;
  var maxAbs = -1.0;
  var sumAbs = 0.0;
  var sumSq = 0.0;
  var passCount = 0;

  for (var i = 0; i < results.length; i++) {
    final e = results[i].errMv.abs();
    if (e > maxAbs) {
      maxAbs = e;
      maxIdx = i;
    }
    sumAbs += e;
    sumSq += e * e;
    if (results[i].passed) passCount++;
  }

  final maxItem = results[maxIdx];
  return SweepSummary(
    passed: passCount == results.length,
    count: results.length,
    passCount: passCount,
    thresholdMv: thresholdMv,
    maxAbsErrMv: _roundTo(maxAbs, 2),
    maxErrMv: _roundTo(maxItem.errMv, 2),
    maxErrAtV: maxItem.setV,
    maxErrCh: maxItem.channel,
    avgAbsErrMv: _roundTo(sumAbs / results.length, 2),
    rmseMv: _roundTo(math.sqrt(sumSq / results.length), 2),
  );
}

ChannelRecommendation? fitSweepRecommendation({
  required List<SweepPoint> points,
  required String channel,
  required int curGain,
  required int curOffset,
}) {
  if (points.length < 2) return null;
  final n = points.length;
  var sumX = 0.0;
  var sumY = 0.0;
  for (final p in points) {
    sumX += p.setMv;
    sumY += p.measMv;
  }
  final meanX = sumX / n;
  final meanY = sumY / n;

  var sxx = 0.0;
  var sxy = 0.0;
  for (final p in points) {
    final dx = p.setMv - meanX;
    sxx += dx * dx;
    sxy += dx * (p.measMv - meanY);
  }
  if (sxx < 1e-6) return null;

  final a = sxy / sxx;
  if (a <= 0.5 || a >= 1.5) return null;
  final b = meanY - a * meanX;

  final gCur = curGain / 10000.0;
  final oCurMv = curOffset / 10.0;
  final gNew = gCur / a;
  final oNewMv = oCurMv - (gCur * b) / a;

  final recGain = (gNew * 10000).round();
  final recOffset = (oNewMv * 10).round();

  var sqBefore = 0.0;
  var sqAfter = 0.0;
  for (final p in points) {
    sqBefore += p.errMv * p.errMv;
    final residual = p.measMv - (a * p.setMv + b);
    sqAfter += residual * residual;
  }

  return ChannelRecommendation(
    channel: channel,
    curGain: curGain,
    curOffset: curOffset,
    recGain: recGain,
    recOffset: recOffset,
    deltaGain: recGain - curGain,
    deltaOffset: recOffset - curOffset,
    slopeErrPct: (a - 1.0) * 100.0,
    beforeRmseMv: math.sqrt(sqBefore / n),
    estAfterRmseMv: math.sqrt(sqAfter / n),
    inRange: recGain >= 8500 && recGain <= 11500 && recOffset >= -2000 && recOffset <= 2000,
  );
}

// ======================== 编解码辅助 ========================

List<int>? parseHexBytes(String text) {
  final clean = text.replaceAll(',', ' ').trim();
  if (clean.isEmpty) return [];
  final tokens = clean.split(RegExp(r'\s+'));
  final out = <int>[];
  final hexRe = RegExp(r'^[0-9a-fA-F]+$');
  for (final tok in tokens) {
    if (!hexRe.hasMatch(tok) || tok.length.isOdd) return null;
    for (var i = 0; i < tok.length; i += 2) {
      out.add(int.parse(tok.substring(i, i + 2), radix: 16));
    }
  }
  return out;
}

String toHex(List<int> bytes) {
  return bytes
      .map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0').toUpperCase())
      .join(' ');
}

String bytesToAscii(List<int> raw) {
  final sb = StringBuffer();
  for (final b in raw) {
    sb.write((b >= 32 && b <= 126) ? String.fromCharCode(b) : '.');
  }
  return sb.toString();
}

String shortUuid(String? uuid) {
  if (uuid == null || uuid.isEmpty) return '--';
  final u = uuid.trim().toLowerCase();
  if (u.length == 36 &&
      u.startsWith('0000') &&
      u.endsWith('-0000-1000-8000-00805f9b34fb')) {
    return u.substring(4, 8).toUpperCase();
  }
  if (u.length == 4) return u.toUpperCase();
  return u.substring(0, math.min(8, u.length)).toUpperCase();
}
