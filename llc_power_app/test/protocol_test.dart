import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:llc_power_app/core/protocol.dart';
import 'package:llc_power_app/models/power_models.dart';

void main() {
  group('CRC16 and Frame Packing', () {
    test('packFrame matches known telemetry query hex AA 55 00 01 C0 70', () {
      final frame = packFrame(kCmdGetTelemetry);
      expect(toHex(frame), 'AA 55 00 01 C0 70');
    });

    test('FrameParser handles chunked bytes, noise, and CRC errors', () {
      final parser = FrameParser();
      final f1 = packFrame(kCmdRespAck, [kCmdSetPower, 0x00]);
      final f2 = packFrame(kCmdRespParam, [0x01, 0xE8, 0xFD, 0x00, 0x00]);
      final bad = Uint8List.fromList([0xAA, 0x55, 0x00, 0x01, 0x00, 0x00]);

      final stream = <int>[0x12, 0x34, ...f1, ...bad, ...f2];
      final parsed = <ParsedFrame>[];
      // Feed 2 bytes at a time to simulate BLE fragmentation
      for (var i = 0; i < stream.length; i += 2) {
        final end = (i + 2 > stream.length) ? stream.length : i + 2;
        parsed.addAll(parser.feed(stream.sublist(i, end)));
      }

      expect(parsed.length, 2);
      expect(parsed[0].cmd, kCmdRespAck);
      expect(parsed[0].payload, [kCmdSetPower, 0x00]);
      expect(parsed[1].cmd, kCmdRespParam);
      expect(parser.crcErrors, 1);
    });
  });

  group('Payload Decoders', () {
    test('parseTelemetry decodes 14-byte payload accurately', () {
      final bd = ByteData(14);
      bd.setUint16(0, 4800, Endian.little); // 48.00V
      bd.setUint16(2, 500, Endian.little); // 5.00A
      bd.setUint16(4, 15400, Endian.little); // 1.5400V
      bd.setUint16(6, 5000, Endian.little); // 0.5000V
      bd.setInt16(8, 365, Endian.little); // 36.5C
      bd.setInt16(10, -999, Endian.little); // disconnected -> null
      bd.setUint8(12, 0x02 | 0x40 | 0x20 | 0x04); // RUNNING + CC + FAN_MANUAL + OVP
      bd.setUint8(13, 65); // 65%

      final t = parseTelemetry(bd.buffer.asUint8List());
      expect(t, isNotNull);
      expect(t!.vout, 48.0);
      expect(t.iout, 5.0);
      expect(t.power, 240.0);
      expect(t.dacCv, 1.54);
      expect(t.dacCc, 0.5);
      expect(t.ta, 36.5);
      expect(t.tb, isNull);
      expect(t.stateCode, 2);
      expect(t.state, 'RUNNING');
      expect(t.ccMode, isTrue);
      expect(t.fanManual, isTrue);
      expect(t.fan, 65);
      expect(t.faults, ['OVP']);
    });

    test('parseDeviceInfo decodes 14-byte payload accurately', () {
      final bd = ByteData(14);
      bd.setUint8(0, 0x10);
      bd.setUint8(1, 0x10);
      bd.setUint16(2, 3927, Endian.little);
      bd.setUint16(4, 6200, Endian.little);
      bd.setUint16(6, 2500, Endian.little);
      bd.setUint16(8, 1234, Endian.little);
      bd.setUint16(10, 567, Endian.little);
      bd.setUint16(12, 2048, Endian.little);

      final info = parseDeviceInfo(bd.buffer.asUint8List());
      expect(info, isNotNull);
      expect(info!.protoVer, '0x10');
      expect(info.fwVer, '0x10');
      expect(info.voutMinV, 39.27);
      expect(info.voutMaxV, 62.0);
      expect(info.ioutMaxA, 25.0);
      expect(info.dcvMv, 1234);
      expect(info.dccMv, 567);
      expect(info.izero, 2048);
    });

    test('parseAdcRaw decodes 6 channels', () {
      final bd = ByteData(12);
      for (var i = 0; i < 6; i++) {
        bd.setUint16(i * 2, 1000 + i * 100, Endian.little);
      }
      final adc = parseAdcRaw(bd.buffer.asUint8List());
      expect(adc, isNotNull);
      expect(adc!.vout, 1000);
      expect(adc.dacCv, 1100);
      expect(adc.iout, 1200);
      expect(adc.dacCc, 1300);
      expect(adc.tempA, 1400);
      expect(adc.tempB, 1500);
    });
  });

  group('Formulas and Sweep Fitting', () {
    test('calcDacCvFromVout and calcDacCcFromIout stay in 0..2.5V', () {
      // Upper safety clamp is 77.0V -> (79.603 - 77.0) / 16.1323 ≈ 0.1614V
      expect(calcDacCvFromVout(79.603), closeTo(0.1614, 0.001));
      expect(calcDacCvFromVout(74.95), closeTo(0.2884, 0.001));
      expect(calcDacCvFromVout(39.272), closeTo(2.5, 0.001));
      expect(calcDacCcFromIout(5.0, 100), closeTo(0.4866, 0.01));
    });

    test('fitSweepRecommendation computes expected Gain/Offset', () {
      // Suppose measured is 1.02 * set + 5mV while current Gain=10000, Offset=0
      final pts = <SweepPoint>[
        for (var i = 1; i <= 5; i++)
          SweepPoint(
            idx: i,
            channel: 'cv',
            setV: i * 0.4,
            setMv: i * 400.0,
            adcRaw: 0,
            measMv: 1.02 * (i * 400.0) + 5.0,
            errMv: 0.02 * (i * 400.0) + 5.0,
            passed: false,
          ),
      ];
      final rec = fitSweepRecommendation(
        points: pts,
        channel: 'cv',
        curGain: 10000,
        curOffset: 0,
      );
      expect(rec, isNotNull);
      expect(rec!.recGain, closeTo(9804, 2));
      expect(rec.recOffset, closeTo(-49, 2));
      expect(rec.inRange, isTrue);
    });
  });
}
