import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('同梱するライセンス文が、実際のファイルとして存在し、必要な文言を含む', () {
    final notice = File('assets/licenses/kuromoji-ipadic-NOTICE.txt')
        .readAsStringSync();
    final apache = File('assets/licenses/kuromoji-LICENSE-Apache-2.0.txt')
        .readAsStringSync();
    expect(notice, contains('Atilika Inc.'));
    expect(notice, contains('mecab-ipadic'));
    expect(notice, contains('NO WARRANTY')); // 配布の条件になっている「保証なし」の条項
    expect(notice, contains('Nara Institute of Science and Technology'));
    expect(apache, contains('Apache License'));
    expect(apache, contains('Version 2.0'));
  });

  test('pubspec が、ライセンス文をアセットとして同梱している', () {
    final y = File('pubspec.yaml').readAsStringSync();
    expect(y, contains('assets/licenses/'));
  });

  test('jp_transliterate パッケージが、依存に入っている', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('jp_transliterate'),
    );
    expect(kIsWeb, isFalse);
  });
}
