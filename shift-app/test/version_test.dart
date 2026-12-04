import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shift_app/ui/settings_screen.dart';

void main() {
  test('画面に出すバージョンが pubspec.yaml と一致する', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    final v = line.split(':')[1].trim().split('+')[0];
    expect(appVersion, v);
  });
}
