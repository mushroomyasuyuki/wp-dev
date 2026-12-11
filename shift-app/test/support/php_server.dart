// テスト用：本物のPHPサーバー（組み込みサーバー）と、テスト用データベースを使って、アプリの通信部分を確かめる。
// 必要なもの：php、MySQL互換のデータベース（環境変数 SHIFT_TEST_DSN など。tests/run.php と同じ）。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class PhpServer {
  PhpServer._(this.process, this.port, this.dir, this.setupSecret, {this.wpDir});
  final Process process;
  final int port;
  final Directory dir;
  final String setupSecret;
  final String? wpDir; // WordPress のプラグインに対してテストするときの、WordPress のフォルダ

  bool get isWp => wpDir != null;

  /// アプリに入れる「サーバーのURL」。WordPress のときは、入口（/shift-app）つき。
  String get baseUrl => 'http://127.0.0.1:$port${isWp ? '/shift-app' : ''}';
  String get _origin => 'http://127.0.0.1:$port';

  /// 本物の WordPress（とテスト用のデータベース）に、プラグインを入れて動かす。
  /// 環境変数 SHIFT_WP_DIR（既定：/tmp/claude-0/wpbuild/wpsite）に、wp-config.php つきの WordPress が必要。
  static Future<PhpServer> startWp() async {
    final wp = Platform.environment['SHIFT_WP_DIR'] ?? '/tmp/claude-0/wpbuild/wpsite';
    final plugin = Directory('${Directory.current.path}/../shift-wp-plugin/shift-app-connect').absolute.path;
    await Process.run('rm', ['-rf', '$wp/wp-content/plugins/shift-app-connect']);
    await Process.run('cp', ['-r', plugin, '$wp/wp-content/plugins/shift-app-connect']);
    final port = 20000 + Random().nextInt(20000);
    final dir = await Directory.systemTemp.createTemp('shift-dart-wp-');
    final p = await Process.start('php', ['-S', '127.0.0.1:$port', '-t', wp],
        environment: {'WP_TEST_URL': 'http://127.0.0.1:$port', 'PATH': Platform.environment['PATH'] ?? '/usr/bin'});
    p.stdout.drain<void>();
    p.stderr.drain<void>();
    final s = PhpServer._(p, port, dir, '', wpDir: wp);
    await s._wpRun("update_option('permalink_structure', '/%postname%/'); activate_plugin('shift-app-connect/shift-app-connect.php');");
    await Future<void>.delayed(const Duration(milliseconds: 900));
    return s;
  }

  /// WordPress を読み込んで、PHPのコードを実行する。
  Future<String> _wpRun(String code) async {
    final f = File('${dir.path}/run.php');
    f.writeAsStringSync("<?php \$_SERVER['HTTP_HOST']='127.0.0.1'; \$_SERVER['REQUEST_URI']='/'; require '$wpDir/wp-load.php'; "
        "require_once ABSPATH.'wp-admin/includes/plugin.php'; $code");
    final r = await Process.run('php', [f.path], environment: {'WP_TEST_URL': _origin, 'PATH': Platform.environment['PATH'] ?? '/usr/bin'});
    return '${r.stdout}${r.stderr}';
  }

  static String _rand(int n) {
    final r = Random.secure();
    return List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  static Future<PhpServer> start() async {
    final root = Directory('${Directory.current.path}/../shift-server').absolute.path;
    final dir = await Directory.systemTemp.createTemp('shift-dart-');
    await Directory('${dir.path}/app').create();
    for (final f in Directory('$root/app').listSync().whereType<File>()) {
      if (f.path.endsWith('.php') || f.path.endsWith('.sql')) f.copySync('${dir.path}/app/${f.uri.pathSegments.last}');
    }
    final secret = _rand(64);
    final dsn = Platform.environment['SHIFT_TEST_DSN'] ?? 'mysql:unix_socket=/tmp/claude-0/mdb/sock;dbname=shifttest;charset=utf8mb4';
    final user = Platform.environment['SHIFT_TEST_USER'] ?? 'shift';
    final pass = Platform.environment['SHIFT_TEST_PASS'] ?? 'testpass';
    File('${dir.path}/app/config.php').writeAsStringSync(
        "<?php return ['db_dsn'=>'$dsn','db_user'=>'$user','db_pass'=>'$pass','pepper'=>'${_rand(64)}','setup_secret'=>'$secret'];");
    // テーブルを作り直す
    final reset = await Process.run('php', [
      '-r',
      "\$p=new PDO('$dsn','$user','$pass');\$p->exec('SET FOREIGN_KEY_CHECKS=0');"
          "foreach(['attendance','punches','availability','submissions','periods','staff','stores','rate_limits'] as \$t)\$p->exec('DROP TABLE IF EXISTS '.\$t);"
    ]);
    if (reset.exitCode != 0) throw StateError('データベースの準備に失敗: ${reset.stderr}');
    final port = 20000 + Random().nextInt(20000);
    final p = await Process.start('php', ['-S', '127.0.0.1:$port', '-t', '$root/public', '$root/public/index.php'],
        environment: {'SHIFT_APP_DIR': '${dir.path}/app', 'PATH': Platform.environment['PATH'] ?? '/usr/bin'});
    p.stdout.drain<void>();
    p.stderr.drain<void>();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    return PhpServer._(p, port, dir, secret);
  }

  /// データベースのテーブルを消して、初期設定（/setup）を、もう一度できる状態に戻す。
  Future<void> reset() async {
    if (isWp) {
      await _wpRun('ShiftAppConnect\\Installer::dropAll(); ShiftAppConnect\\Installer::createTables();');
      return;
    }
    final dsn = Platform.environment['SHIFT_TEST_DSN'] ?? 'mysql:unix_socket=/tmp/claude-0/mdb/sock;dbname=shifttest;charset=utf8mb4';
    final user = Platform.environment['SHIFT_TEST_USER'] ?? 'shift';
    final pass = Platform.environment['SHIFT_TEST_PASS'] ?? 'testpass';
    final r = await Process.run('php', [
      '-r',
      "\$p=new PDO('$dsn','$user','$pass');\$p->exec('SET FOREIGN_KEY_CHECKS=0');"
          "foreach(['attendance','punches','availability','submissions','periods','staff','stores','rate_limits'] as \$t)\$p->exec('DROP TABLE IF EXISTS '.\$t);"
    ]);
    if (r.exitCode != 0) throw StateError('データベースを空にできませんでした: ${r.stderr}');
    final lock = File('${dir.path}/app/.installed');
    if (lock.existsSync()) lock.deleteSync();
  }

  /// 初期設定ページを使って、お店と接続キーを作る。
  Future<String> setup(String storeName) async {
    if (isWp) {
      final out = await _wpRun('echo "KEY=" . ShiftAppConnect\\Admin::makeKey();');
      final m = RegExp(r'KEY=([A-Za-z0-9_-]{43})').firstMatch(out);
      if (m == null) throw StateError('WordPress で接続キーを作れませんでした: $out');
      return m.group(1)!;
    }
    final c = HttpClient();
    try {
      final req = await c.postUrl(Uri.parse('$baseUrl/setup'));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      req.write('secret=$setupSecret&store=${Uri.encodeQueryComponent(storeName)}');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      final m = RegExp(r'id="key">([A-Za-z0-9_-]{43})<').firstMatch(body);
      if (m == null) throw StateError('接続キーが作れませんでした: $body');
      return m.group(1)!;
    } finally {
      c.close();
    }
  }

  /// スタッフとして、専用リンクに希望を出す（ブラウザの代わり）。
  Future<Map<String, dynamic>> submitAsStaff(String token, String period, Map<String, int> days, {String note = '', Map<String, List<int>>? times}) async {
    final c = HttpClient();
    try {
      final req = await c.postUrl(Uri.parse('$baseUrl/s/$token/availability'));
      req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
      req.add(utf8.encode(jsonEncode({'period': period, 'days': days, 'note': note, 'times': ?times})));
      final res = await req.close();
      return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    } finally {
      c.close();
    }
  }

  /// スタッフとして、打刻する（GPSなら lat/lng/accuracy、QRなら qr）。
  Future<Map<String, dynamic>> punchAsStaff(String token, Map<String, dynamic> body) async {
    final c = HttpClient();
    try {
      final req = await c.postUrl(Uri.parse('$baseUrl/s/$token/punch'));
      req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close();
      return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    } finally {
      c.close();
    }
  }

  Future<String> getPage(String token, {String query = ''}) async {
    final c = HttpClient();
    try {
      final req = await c.getUrl(Uri.parse('$baseUrl/s/$token$query'));
      final res = await req.close();
      return await res.transform(utf8.decoder).join();
    } finally {
      c.close();
    }
  }

  Future<void> stop() async {
    process.kill();
    await dir.delete(recursive: true);
  }
}
