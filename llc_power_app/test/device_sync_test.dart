import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/core/protocol.dart';
import 'package:llc_power_app/data/transports/power_transport.dart';
import 'package:llc_power_app/providers/app_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoopbackMcuTransport implements PowerTransport {
  bool _open = true;
  final PowerSession session;
  final int protoVer = 0x11;
  final int targetVoutMv = 60250;
  final int targetIoutMa = 10500;
  final int fanPacked = 0x146; // manual=1, duty=70%
  final List<int> seenCmds = [];

  _LoopbackMcuTransport(this.session);

  @override
  bool get isOpen => _open;

  @override
  Future<void> close() async => _open = false;

  @override
  Future<void> write(List<int> data) async {
    final parser = FrameParser();
    for (final f in parser.feed(data)) {
      seenCmds.add(f.cmd);
      if (f.cmd == kCmdSysAction && f.payload.length == 1) {
        final act = f.payload[0];
        if (act == kSysActGetInfo) {
          final p = <int>[
            protoVer,
            protoVer,
            0x57, 0x0F, // 39.27V
            0x14, 0x1E, // 77.00V
            0xC4, 0x09, // 25.00A
            0, 0,
            0, 0,
            0, 0,
          ];
          session.handleRawRx(packFrame(kCmdRespDeviceInfo, p));
        } else if (act == kSysActSaveUserCfg || act == kSysActResetUserCfg) {
          session.handleRawRx(packFrame(kCmdRespAck, [f.cmd, 0]));
        }
      } else if (f.cmd == kCmdParamGet && f.payload.length == 1) {
        final pid = f.payload[0];
        final val = switch (pid) {
          kParamTargetVoutMv => targetVoutMv,
          kParamTargetIoutMa => targetIoutMa,
          kParamFanState => fanPacked,
          _ => 12345,
        };
        session.handleRawRx(
          packFrame(kCmdRespParam, [
            pid,
            val & 0xFF,
            (val >> 8) & 0xFF,
            (val >> 16) & 0xFF,
            (val >> 24) & 0xFF,
          ]),
        );
      }
    }
  }
}

void main() {
  test('ControlDraftNotifier separates applied targets from active edits', () {
    final container = ProviderContainer(
      overrides: [autoInitProvider.overrideWithValue(false)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(controlDraftProvider.notifier);
    notifier.setTargetV(52.0);
    notifier.setEditing(v: true);

    notifier.syncFromDevice(
      targetV: 60.25,
      targetI: 10.5,
      fanManual: true,
      fanDuty: 70,
    );

    var st = container.read(controlDraftProvider);
    // Active V edit stays untouched while appliedV reflects MCU reality.
    expect(st.targetV, 52.0);
    expect(st.appliedV, 60.25);
    expect(st.isVDirty, isTrue);
    // Inactive I edit adopts MCU value cleanly.
    expect(st.targetI, 10.5);
    expect(st.appliedI, 10.5);
    expect(st.isIDirty, isFalse);
    expect(st.fanDuty, 70);
    expect(st.appliedFanManual, isTrue);
    expect(st.syncedFromDevice, isTrue);
    expect(st.configDirty, isFalse);

    notifier.markViApplied(vout: 52.0);
    st = container.read(controlDraftProvider);
    expect(st.isVDirty, isFalse);
    expect(st.configDirty, isTrue);

    notifier.markUserCfgSaved();
    expect(container.read(controlDraftProvider).configDirty, isFalse);

    notifier.resetSync();
    st = container.read(controlDraftProvider);
    expect(st.appliedV, isNull);
    expect(st.appliedI, isNull);
    expect(st.syncedFromDevice, isFalse);
  });

  test('PowerSession queries DeviceInfo, params, and saves user cfg with ACK', () async {
    final session = PowerSession();
    final transport = _LoopbackMcuTransport(session);
    session.attach(transport);

    final info = await session.queryDeviceInfo();
    expect(info?.protoVer, '0x11');

    final vMv = await session.queryParam(kParamTargetVoutMv);
    final iMa = await session.queryParam(kParamTargetIoutMa);
    final fan = await session.queryParam(kParamFanState);
    expect(vMv, 60250);
    expect(iMa, 10500);
    expect(fan, 0x146);

    await session.sysAction(kSysActSaveUserCfg);
    expect(transport.seenCmds.contains(kCmdSysAction), isTrue);
  });

  test('SettingsRepository persists control draft offline preferences', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SettingsRepository();

    await repo.saveControlDraft(
      viAutoSend: true,
      fanDuty: 85,
      lastTargetV: 62.5,
      lastTargetI: 12.0,
    );
    final loaded = await repo.load();
    expect(loaded.viAutoSend, isTrue);
    expect(loaded.lastFanDuty, 85);
    expect(loaded.lastTargetV, 62.5);
    expect(loaded.lastTargetI, 12.0);
  });
}
