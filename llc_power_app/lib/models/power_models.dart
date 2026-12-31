import 'dart:convert';

enum SeedTheme { blue, teal, amber, violet, cyber, shadcn }

enum AppColorStyle { vivid, tinted, soft, monochrome }

enum AppGlassMode { none, standard, ultra }

enum DisplayFilterMode { off, balanced, steady }

enum UpdateSourceMode { auto, gitcode, github, customMirror }

class ConnectionStatus {
  final bool connected;
  final String mode; // 'ble'
  final String target;
  final String targetName;
  final int? bleMtu;
  final int bleMaxPayload;
  final int bleTxChunk;
  final String? bleNotifyUuid;
  final String? bleWriteUuid;

  const ConnectionStatus({
    this.connected = false,
    this.mode = 'ble',
    this.target = '',
    this.targetName = '',
    this.bleMtu,
    this.bleMaxPayload = 20,
    this.bleTxChunk = 20,
    this.bleNotifyUuid,
    this.bleWriteUuid,
  });

  ConnectionStatus copyWith({
    bool? connected,
    String? mode,
    String? target,
    String? targetName,
    int? bleMtu,
    bool clearBleMtu = false,
    int? bleMaxPayload,
    int? bleTxChunk,
    String? bleNotifyUuid,
    bool clearNotifyUuid = false,
    String? bleWriteUuid,
    bool clearWriteUuid = false,
  }) {
    return ConnectionStatus(
      connected: connected ?? this.connected,
      mode: mode ?? this.mode,
      target: target ?? this.target,
      targetName: targetName ?? this.targetName,
      bleMtu: clearBleMtu ? null : (bleMtu ?? this.bleMtu),
      bleMaxPayload: bleMaxPayload ?? this.bleMaxPayload,
      bleTxChunk: bleTxChunk ?? this.bleTxChunk,
      bleNotifyUuid: clearNotifyUuid ? null : (bleNotifyUuid ?? this.bleNotifyUuid),
      bleWriteUuid: clearWriteUuid ? null : (bleWriteUuid ?? this.bleWriteUuid),
    );
  }
}

class DeviceInfo {
  final String protoVer;
  final String fwVer;
  final double voutMinV;
  final double voutMaxV;
  final double ioutMaxA;
  final int dcvMv;
  final int dccMv;
  final int izero;

  const DeviceInfo({
    this.protoVer = '--',
    this.fwVer = '--',
    this.voutMinV = 39.27,
    this.voutMaxV = 77.00,
    this.ioutMaxA = 25.0,
    this.dcvMv = 0,
    this.dccMv = 0,
    this.izero = 0,
  });
}

class TelemetryData {
  final double? vout;
  final double? iout;
  final double? power;
  final double? dacCv;
  final double? dacCc;
  final double? ta;
  final double? tb;
  final int stateCode;
  final String state;
  final bool ccMode;
  final bool fanManual;
  final int? fan;
  final List<String> faults;
  final int flags;

  const TelemetryData({
    this.vout,
    this.iout,
    this.power,
    this.dacCv,
    this.dacCc,
    this.ta,
    this.tb,
    this.stateCode = 0,
    this.state = 'STANDBY',
    this.ccMode = false,
    this.fanManual = false,
    this.fan,
    this.faults = const [],
    this.flags = 0,
  });

  bool get isStandby => stateCode == 0;
  bool get isRunning => stateCode == 1 || stateCode == 2;
  bool get hasFault => faults.isNotEmpty;
}

class AdcRawData {
  final int? vout;
  final int? dacCv;
  final int? iout;
  final int? dacCc;
  final int? tempA;
  final int? tempB;

  const AdcRawData({
    this.vout,
    this.dacCv,
    this.iout,
    this.dacCc,
    this.tempA,
    this.tempB,
  });

  int? byChannel(String ch) => ch == 'cv' ? dacCv : dacCc;
}

class HistoryPoint {
  final int t;
  final String ts;
  final double vout;
  final double iout;
  final double power;
  final double? ta;
  final double? tb;
  final int? fan;

  const HistoryPoint({
    required this.t,
    required this.ts,
    required this.vout,
    required this.iout,
    required this.power,
    this.ta,
    this.tb,
    this.fan,
  });
}

class ParamDef {
  final int id;
  final String name;
  final int defaultValue;
  final String unit;

  const ParamDef({
    required this.id,
    required this.name,
    required this.defaultValue,
    required this.unit,
  });
}

class CommStats {
  final int txCount;
  final int rxCount;
  final int txBytes;
  final int rxBytes;
  final int crcErrors;

  const CommStats({
    this.txCount = 0,
    this.rxCount = 0,
    this.txBytes = 0,
    this.rxBytes = 0,
    this.crcErrors = 0,
  });
}

enum LogLevel { info, ok, err, warn }

class LogEntry {
  final String ts;
  final String msg;
  final LogLevel level;

  const LogEntry({
    required this.ts,
    required this.msg,
    required this.level,
  });
}

class RawLogEntry {
  final String ts;
  final String dir; // 'TX' | 'RX'
  final int len;
  final String hex;
  final String ascii;

  const RawLogEntry({
    required this.ts,
    required this.dir,
    required this.len,
    required this.hex,
    required this.ascii,
  });
}

class CustomSlot {
  final String name;
  final String mode; // 'FRAME' | 'HEX' | 'ASCII'
  final String data;

  const CustomSlot({
    required this.name,
    required this.mode,
    required this.data,
  });

  CustomSlot copyWith({String? name, String? mode, String? data}) {
    return CustomSlot(
      name: name ?? this.name,
      mode: mode ?? this.mode,
      data: data ?? this.data,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'mode': mode,
        'data': data,
      };

  factory CustomSlot.fromJson(Map<String, dynamic> json) {
    final m = (json['mode'] ?? 'FRAME').toString().toUpperCase();
    return CustomSlot(
      name: (json['name'] ?? '未命名命令').toString(),
      mode: (m == 'FRAME' || m == 'HEX' || m == 'ASCII') ? m : 'FRAME',
      data: (json['data'] ?? '').toString(),
    );
  }

  static String encodeList(List<CustomSlot> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList());

  static List<CustomSlot> decodeList(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(CustomSlot.fromJson)
        .toList();
  }
}

class SerialPortItem {
  final String device;
  final String description;
  final String label;

  const SerialPortItem({
    required this.device,
    required this.description,
    required this.label,
  });
}

class BleMfgDataItem {
  final String companyId;
  final String hex;
  final String ascii;
  final int len;

  const BleMfgDataItem({
    required this.companyId,
    required this.hex,
    required this.ascii,
    required this.len,
  });
}

class BleServiceDataItem {
  final String uuid;
  final String shortUuid;
  final String hex;
  final String ascii;
  final int len;

  const BleServiceDataItem({
    required this.uuid,
    required this.shortUuid,
    required this.hex,
    required this.ascii,
    required this.len,
  });
}

class BleDeviceItem {
  final String name;
  final String localName;
  final String address;
  final int rssi;
  final int? txPower;
  final List<String> serviceUuids;
  final List<String> shortUuids;
  final List<BleMfgDataItem> manufacturerData;
  final List<BleServiceDataItem> serviceData;
  final bool recommended;

  const BleDeviceItem({
    required this.name,
    required this.localName,
    required this.address,
    required this.rssi,
    this.txPower,
    this.serviceUuids = const [],
    this.shortUuids = const [],
    this.manufacturerData = const [],
    this.serviceData = const [],
    this.recommended = false,
  });

  bool get hasAdvPayload =>
      serviceUuids.isNotEmpty ||
      manufacturerData.isNotEmpty ||
      serviceData.isNotEmpty ||
      txPower != null ||
      localName.isNotEmpty;
}

class SweepConfig {
  final String channel; // 'cv' | 'cc' | 'both'
  final double startV;
  final double stopV;
  final double stepV;
  final int settleMs;
  final int samplesPerPoint;
  final double thresholdMv;

  const SweepConfig({
    this.channel = 'cv',
    this.startV = 0.10,
    this.stopV = 2.40,
    this.stepV = 0.10,
    this.settleMs = 260,
    this.samplesPerPoint = 3,
    this.thresholdMv = 5.0,
  });
}

class SweepPoint {
  final int idx;
  final String channel; // 'cv' | 'cc'
  final double setV;
  final double setMv;
  final double adcRaw;
  final double measMv;
  final double errMv;
  final bool passed;

  const SweepPoint({
    required this.idx,
    required this.channel,
    required this.setV,
    required this.setMv,
    required this.adcRaw,
    required this.measMv,
    required this.errMv,
    required this.passed,
  });
}

class SweepSummary {
  final bool passed;
  final int count;
  final int passCount;
  final double thresholdMv;
  final double maxAbsErrMv;
  final double maxErrMv;
  final double maxErrAtV;
  final String maxErrCh;
  final double avgAbsErrMv;
  final double rmseMv;

  const SweepSummary({
    required this.passed,
    required this.count,
    required this.passCount,
    required this.thresholdMv,
    required this.maxAbsErrMv,
    required this.maxErrMv,
    required this.maxErrAtV,
    required this.maxErrCh,
    required this.avgAbsErrMv,
    required this.rmseMv,
  });
}

class SweepState {
  final bool running;
  final SweepConfig? config;
  final int progress;
  final int total;
  final String? currentChannel;
  final double? currentSetV;
  final List<SweepPoint> results;
  final SweepSummary? summary;
  final String? error;

  const SweepState({
    this.running = false,
    this.config,
    this.progress = 0,
    this.total = 0,
    this.currentChannel,
    this.currentSetV,
    this.results = const [],
    this.summary,
    this.error,
  });

  SweepState copyWith({
    bool? running,
    SweepConfig? config,
    int? progress,
    int? total,
    String? currentChannel,
    double? currentSetV,
    List<SweepPoint>? results,
    SweepSummary? summary,
    bool clearSummary = false,
    String? error,
    bool clearError = false,
  }) {
    return SweepState(
      running: running ?? this.running,
      config: config ?? this.config,
      progress: progress ?? this.progress,
      total: total ?? this.total,
      currentChannel: currentChannel ?? this.currentChannel,
      currentSetV: currentSetV ?? this.currentSetV,
      results: results ?? this.results,
      summary: clearSummary ? null : (summary ?? this.summary),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class ChannelRecommendation {
  final String channel; // 'cv' | 'cc'
  final int curGain;
  final int curOffset;
  final int recGain;
  final int recOffset;
  final int deltaGain;
  final int deltaOffset;
  final double slopeErrPct;
  final double beforeRmseMv;
  final double estAfterRmseMv;
  final bool inRange;

  const ChannelRecommendation({
    required this.channel,
    required this.curGain,
    required this.curOffset,
    required this.recGain,
    required this.recOffset,
    required this.deltaGain,
    required this.deltaOffset,
    required this.slopeErrPct,
    required this.beforeRmseMv,
    required this.estAfterRmseMv,
    required this.inRange,
  });
}

class VoutCalPoint {
  final int idx;
  final int count;
  final int voutMv;
  final int dac01Mv;
  final int adcRaw;

  const VoutCalPoint({
    required this.idx,
    required this.count,
    required this.voutMv,
    required this.dac01Mv,
    this.adcRaw = 0,
  });

  double get voutV => voutMv / 1000.0;
  double get dacV => dac01Mv / 10000.0;
}
