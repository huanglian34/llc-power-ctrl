import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/session/power_session.dart';
import '../models/power_models.dart';
import 'control_provider.dart';
import 'logs_provider.dart';
import 'params_provider.dart';
import 'telemetry_provider.dart';

class DeviceInfoNotifier extends Notifier<DeviceInfo> {
  @override
  DeviceInfo build() => const DeviceInfo();

  void update(DeviceInfo info) {
    state = info;
  }
}

final deviceInfoProvider = NotifierProvider<DeviceInfoNotifier, DeviceInfo>(
  DeviceInfoNotifier.new,
);

final powerSessionProvider = Provider<PowerSession>((ref) {
  final session = PowerSession();

  session.onLog = (msg, level) {
    ref.read(logsProvider.notifier).addLog(msg, level);
  };
  session.onRawLog = (dir, raw) {
    ref.read(logsProvider.notifier).addRawLog(dir, raw);
  };
  session.onStatsChanged = (stats) {
    ref.read(logsProvider.notifier).updateStats(stats);
  };
  session.onTelemetry = (data) {
    ref.read(telemetryProvider.notifier).ingestTelemetry(data);
  };
  session.onDeviceInfo = (info) {
    ref.read(deviceInfoProvider.notifier).update(info);
  };
  session.onParamValue = (pid, val) {
    ref.read(paramsProvider.notifier).updateParam(pid, val);
  };
  session.onAdcRaw = (adc) {
    ref.read(telemetryProvider.notifier).ingestAdcRaw(adc);
  };
  session.onViTargetApplied = (vout, iout) {
    ref.read(controlDraftProvider.notifier).markViApplied(
          vout: vout,
          iout: iout,
        );
  };

  ref.onDispose(session.detach);
  return session;
});
