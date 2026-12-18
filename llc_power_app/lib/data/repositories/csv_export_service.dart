import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/power_models.dart';

class CsvExportService {
  String buildSweepCsv(List<SweepPoint> results) {
    final sb = StringBuffer();
    sb.writeln('idx,channel,set_V,set_mV,adc_raw,meas_mV,err_mV,result');
    for (final r in results) {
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

  String buildHistoryCsv(Iterable<HistoryPoint> history) {
    final sb = StringBuffer();
    sb.writeln('timestamp_ms,time,vout_V,iout_A,power_W,ta_C,tb_C,fan_pct');
    for (final pt in history) {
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
}
