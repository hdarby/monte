// ignore_for_file: avoid_print
//
// Summarises the pacing diagnostics the app records while a tournament runs.
//
//   dart run tool/pacing_report.dart [--path=FILE] [--html=OUT] [--no-open]
//                                    [--delete]
//
// Prints a summary and writes a page of charts, which it opens. Without --path
// it reads the macOS app's own file. --delete removes the data afterwards.
import 'dart:io';

import 'package:monte/features/tournament/data/file_pacing_log.dart';
import 'package:monte/features/tournament/domain/pacing_chart.dart';
import 'package:monte/features/tournament/domain/pacing_log.dart';

void main(List<String> args) {
  var path =
      '${Platform.environment['HOME']}/Library/Containers/com.monteapp.monte/'
      'Data/Library/Application Support/com.monteapp.monte/'
      '${FilePacingLog.fileName}';
  var delete = false;
  var open = true;
  var html = '${Directory.systemTemp.path}/monte_pacing.html';
  for (final a in args) {
    if (a == '--delete') {
      delete = true;
    } else if (a == '--no-open') {
      open = false;
    } else if (a.startsWith('--html=')) {
      html = a.substring('--html='.length);
    } else if (a.startsWith('--path=')) {
      path = a.substring('--path='.length);
    } else {
      print('unknown argument: $a');
      exit(64);
    }
  }
  final file = File(path);
  if (!file.existsSync()) {
    print('No diagnostics at $path');
    return;
  }
  final rounds = FilePacingLog.read(file);
  print(pacingReport(rounds));
  File(html).writeAsStringSync(pacingHtml(rounds));
  print('Charts: $html');
  if (open && Platform.isMacOS) Process.runSync('open', [html]);
  if (delete) {
    file.deleteSync();
    print('Deleted $path');
  }
}
