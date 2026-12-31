import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/core/protocol.dart';
import 'package:llc_power_app/data/transports/power_transport.dart';
import 'package:llc_power_app/providers/app_providers.dart';

class _FakeTransport implements PowerTransport {
  @override
  bool isOpen = true;

  final List<Uint8List> txFrames = [];
  void Function(int cmd, Uint8List payload)? onTxFrame;
  final FrameParser _txParser = FrameParser();

  @override
  Future<void> write(List<int> data) async {
    final bytes = Uint8List.fromList(data);
    txFrames.add(bytes);
    for (final frame in _txParser.feed(bytes)) {
      onTxFrame?.call(frame.cmd, frame.payload);
    }
  }

  @override
  Future<void> close() async {
    isOpen = false;
  }
}

Uint8List _buildAdcRawFrame({
  int vout = 0,
  int dacCv = 0,
  int iout = 0,
  int dacCc = 0,
  int tempA = 3412,
  int tempB = 3412,
}) {
  final bd = ByteData(12);
  bd.setUint16(0, vout, Endian.little);
  bd.setUint16(2, dacCv, Endian.little);
  bd.setUint16(4, iout, Endian.little);
  bd.setUint16(6, dacCc, Endian.little);
  bd.setUint16(8, tempA, Endian.little);
  bd.setUint16(10, tempB, Endian.little);
  return packFrame(kCmdRespAdcRaw, bd.buffer.asUint8List());
}

class _ConnectedConnectionNotifier extends ConnectionNotifier {
  @override
  ConnectionStateData build() {
    return const ConnectionStateData(
      transportMode: 'serial',
      status: ConnectionStatus(
        connected: true,
        mode: 'serial',
        target: 'COM1',
        targetName: 'COM1',
      ),
    );
  }
}

void main() {
  group('PowerSession ADC & ACK concurrency fixes', () {
    late _FakeTransport transport;
    late ProviderContainer container;
    late PowerSession session;

    setUp(() {
      transport = _FakeTransport();
      container = ProviderContainer(
        overrides: [
          autoInitProvider.overrideWithValue(false),
          connectionProvider.overrideWith(_ConnectedConnectionNotifier.new),
        ],
      );
      session = container.read(powerSessionProvider);
      session.attach(transport);
    });

    tearDown(() {
      container.dispose();
    });

    test(
      'waitNextAdcRaw returns fresh 0x85 sample immediately without 50ms throttle lag',
      () async {
        // Seed an initial ADC sample (flushes immediately as first sample).
        session.handleRawRx(_buildAdcRawFrame(vout: 1000, dacCv: 500));
        expect(container.read(telemetryProvider).adcRaw.vout, 1000);
        expect(container.read(telemetryProvider).adcRaw.dacCv, 500);

        // Next 0x85 response arrives within 2ms — well inside the 50ms UI batch window.
        transport.onTxFrame = (cmd, payload) {
          if (cmd == kCmdSysAction &&
              payload.length == 1 &&
              payload[0] == kSysActGetAdcRaw) {
            Future<void>.delayed(const Duration(milliseconds: 2), () {
              session.handleRawRx(_buildAdcRawFrame(vout: 2450, dacCv: 1850));
            });
          }
        };

        final fresh = await session.waitNextAdcRaw();
        expect(fresh, isNotNull);
        expect(fresh!.vout, 2450);
        expect(fresh.dacCv, 1850);
        // Unthrottled getter on TelemetryNotifier also reflects the fresh sample immediately.
        expect(
          container.read(telemetryProvider.notifier).latestAdcRaw.vout,
          2450,
        );
      },
    );

    test('waitNextAdcRaw returns null on timeout instead of stale ADC data',
        () async {
      session.handleRawRx(_buildAdcRawFrame(vout: 1234, dacCv: 999));
      transport.onTxFrame = (_, _) {
        // Simulate dropped 0x85 response
      };

      final timedOut = await session.waitNextAdcRaw(
        timeout: const Duration(milliseconds: 40),
      );
      expect(timedOut, isNull);
    });

    test(
      'concurrent sendCmdReliable calls with same cmd serialize safely while different cmds run in parallel',
      () async {
        final txOrder = <String>[];
        final firstParamAckGate = Completer<void>();

        transport.onTxFrame = (cmd, payload) {
          if (cmd == kCmdParamSet) {
            final pid = payload[0];
            txOrder.add('tx_param_$pid');
            if (pid == kParamDacCvGain) {
              firstParamAckGate.future.then((_) {
                session.handleRawRx(
                  packFrame(kCmdRespAck, [kCmdParamSet, 0]),
                );
              });
            } else {
              Future<void>.microtask(() {
                session.handleRawRx(
                  packFrame(kCmdRespAck, [kCmdParamSet, 0]),
                );
              });
            }
          } else if (cmd == kCmdSetPower) {
            txOrder.add('tx_power_${payload[0]}');
            Future<void>.microtask(() {
              session.handleRawRx(
                packFrame(kCmdRespAck, [kCmdSetPower, 0]),
              );
            });
          }
        };

        final fParam1 = session.paramSet(kParamDacCvGain, 10000);
        final fParam2 = session.paramSet(kParamDacCvOffset, 0);
        // Let fParam1 transmit and block waiting for its ACK
        await Future<void>.delayed(const Duration(milliseconds: 10));
        // Second 0x09 must wait for first 0x09 ACK so it doesn't clobber _ackWaiters[0x09]
        expect(txOrder, ['tx_param_$kParamDacCvGain']);

        // Urgent setPower(false) (cmd 0x02) must NOT be blocked behind cmd 0x09!
        await session.setPower(false);
        expect(
          txOrder,
          ['tx_param_$kParamDacCvGain', 'tx_power_0'],
        );

        // Release first 0x09 ACK -> fParam1 and fParam2 both complete cleanly
        firstParamAckGate.complete();
        await Future.wait([fParam1, fParam2]);
        expect(
          txOrder,
          [
            'tx_param_$kParamDacCvGain',
            'tx_power_0',
            'tx_param_$kParamDacCvOffset',
          ],
        );
      },
    );

    test('getVoutCalPoint fails immediately on negative ACK', () async {
      transport.onTxFrame = (cmd, payload) {
        if (cmd == kCmdCalPtGet) {
          Future<void>.microtask(() {
            session.handleRawRx(
              packFrame(kCmdRespAck, [kCmdCalPtGet, 3]), // BAD_PARAM
            );
          });
        }
      };

      final sw = Stopwatch()..start();
      await expectLater(
        session.getVoutCalPoint(9, timeoutMs: 600),
        throwsA(isA<Exception>()),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(200));
    });
  });

  group('SweepNotifier fresh ADC sampling', () {
    test('records each sweep step fresh 0x85 sample without stale bleed-over',
        () async {
      final transport = _FakeTransport();
      final container = ProviderContainer(
        overrides: [
          autoInitProvider.overrideWithValue(false),
          connectionProvider.overrideWith(_ConnectedConnectionNotifier.new),
        ],
      );
      addTearDown(container.dispose);

      final session = container.read(powerSessionProvider);
      session.attach(transport);

      // Seed stale initial ADC raw value (e.g. CV = 2.5V -> raw ~ 3102)
      session.handleRawRx(_buildAdcRawFrame(dacCv: 3102));
      container.read(paramsProvider.notifier).updateParam(kParamVddaMv, 3300);

      var currentSetCv01Mv = 25000;
      transport.onTxFrame = (cmd, payload) {
        if (cmd == kCmdSetDacRaw) {
          final bd = ByteData.sublistView(payload);
          currentSetCv01Mv = bd.getUint16(0, Endian.little);
          Future<void>.microtask(() {
            session.handleRawRx(packFrame(kCmdRespAck, [kCmdSetDacRaw, 0]));
          });
        } else if (cmd == kCmdParamGet && payload[0] == kParamVddaMv) {
          final bd = ByteData(5);
          bd.setUint8(0, kParamVddaMv);
          bd.setInt32(1, 3300, Endian.little);
          Future<void>.microtask(() {
            session.handleRawRx(
              packFrame(kCmdRespParam, bd.buffer.asUint8List()),
            );
          });
        } else if (cmd == kCmdSysAction && payload[0] == kSysActGetAdcRaw) {
          // Simulate ideal ADC readback for currentSetCv01Mv (0.1mV -> raw = mV * 4095 / 3300)
          final expectedRaw =
              ((currentSetCv01Mv / 10.0) * 4095.0 / 3300.0).round();
          Future<void>.microtask(() {
            session.handleRawRx(_buildAdcRawFrame(dacCv: expectedRaw));
          });
        }
      };

      await container.read(sweepProvider.notifier).startSweep(
            const SweepConfig(
              channel: 'cv',
              startV: 0.50,
              stopV: 1.50,
              stepV: 0.50,
              settleMs: 60,
              samplesPerPoint: 2,
              thresholdMv: 2.0,
            ),
          );

      // Wait until sweep completes
      while (container.read(sweepProvider).running) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final st = container.read(sweepProvider);
      expect(st.error, isNull);
      expect(st.results.length, 3);
      for (final pt in st.results) {
        expect(pt.errMv.abs(), lessThan(1.0));
        expect(pt.passed, isTrue);
      }
    });
  });
}
