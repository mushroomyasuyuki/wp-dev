import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 共有用に作ったファイル（CSV・PNG）には個人情報が入るため、使い終わったら端末内に残さない。
/// 新しく作る前と、アプリの起動時に、以前の出力ファイルを消す。
Future<void> cleanupExportFiles() async {
  try {
    final dir = await getTemporaryDirectory();
    if (!await dir.exists()) return;
    await for (final f in dir.list()) {
      final name = f.uri.pathSegments.isEmpty ? '' : f.uri.pathSegments.last;
      if (f is File && name.startsWith('shift_') && (name.endsWith('.csv') || name.endsWith('.png'))) {
        await f.delete();
      }
    }
  } catch (_) {
    // 消せなくても、アプリの動作は続ける。
  }
}
