import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../../tool/tournaments_doc.dart';

void main() {
  test('docs/tournaments.md matches the presets', () {
    expect(
      File(tournamentsDocPath).readAsStringSync(),
      tournamentsDoc(),
      reason: 'Regenerate with: dart run tool/tournaments_doc.dart',
    );
  });
}
