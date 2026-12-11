// サーバー（さくらのレンタルサーバー）との通信。設計書 §17、§22。
//
// 安全のための決まり：
//  - HTTPS だけ（http は使わない）。証明書の確認は、端末の標準のまま（ゆるめない）。
//  - つなぐ先は、店長が設定画面で入れたURLだけ。転送（リダイレクト）には従わない。
//  - 接続キーは、端末の安全な保管場所（Android Keystore）に入れる。ログには出さない。
//  - 送るのは、スタッフの表示名・希望・確定シフトだけ。時給、PIN、打刻、連絡先は送らない。
//  - 返事の大きさと、待ち時間に上限をつける。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ServerException implements Exception {
  ServerException(this.message, {this.status});
  final String message; // 画面に出せる、日本語の説明
  final int? status;

  @override
  String toString() => message;
}

/// 入力されたURLを確かめて、整える。使えないときは null。
Uri? normalizeServerUrl(String input, {bool allowHttp = false}) {
  final t = input.trim();
  if (t.isEmpty || t.length > 200) return null;
  final u = Uri.tryParse(t);
  if (u == null || !u.hasAuthority || u.host.isEmpty) return null;
  if (u.scheme != 'https' && !(allowHttp && u.scheme == 'http')) return null;
  if (u.userInfo.isNotEmpty || u.hasQuery || u.hasFragment) return null;
  // 先頭が数字だけのホスト名（IPアドレス）や、空白を含む入力は、通常のお店の使い方ではないので断る（テスト時を除く）。
  if (!allowHttp && RegExp(r'^[\d.]+$|^\[').hasMatch(u.host)) return null;
  final path = u.path.endsWith('/') ? u.path.substring(0, u.path.length - 1) : u.path;
  return Uri(scheme: u.scheme, host: u.host, port: u.hasPort ? u.port : null, path: path);
}

/// 自動で連携するときの、つなぎ先（開発元のサーバー）。
const defaultServerUrl = 'https://shift.mush-office.com';

/// サーバーが、接続のたびに知らせる「つながらないと消える日数」の目安（サーバーと同じ値）。
const serverRetentionDays = 90;

final _keyPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
bool isValidServerKey(String key) => _keyPattern.hasMatch(key);

class ServerClient {
  ServerClient(this.base, this.key, {this.timeout = const Duration(seconds: 15), this.allowHttp = false});

  final Uri base;
  final String key;
  final Duration timeout;

  /// テスト用。実際のアプリでは、常に false（https だけを使う）。
  final bool allowHttp;

  static const maxResponseBytes = 1024 * 1024;

  /// スタッフの専用リンク。トークンはURLの中に入る。
  Uri staffLink(String token) => base.replace(path: '${base.path}/s/$token');

  Future<Map<String, dynamic>> _call(String method, String path, [Object? body, bool auth = true]) async {
    if (base.scheme != 'https' && !allowHttp) {
      throw ServerException('安全な接続（https）のサーバーだけ使えます。');
    }
    if (auth && !isValidServerKey(key)) throw ServerException('接続キーの形がちがいます。');
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..autoUncompress = true
      ..userAgent = 'shift-app';
    try {
      final uri = base.replace(path: '${base.path}$path');
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.followRedirects = false;
      if (auth) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
        // さくらのレンタルサーバー（CGI版PHP）では、Authorization ヘッダーがPHPに届かないことがある。
        // そのため、同じキーを X-Shift-Key にも入れる。サーバーは、届いたほうを使う。
        req.headers.set('X-Shift-Key', key);
      }
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(timeout);
      if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
        throw ServerException('サーバーのURLが正しくないようです（転送されました）。', status: res.statusCode);
      }
      final bytes = <int>[];
      await for (final chunk in res.timeout(timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > maxResponseBytes) throw ServerException('サーバーからの返事が大きすぎます。', status: res.statusCode);
      }
      Map<String, dynamic>? json;
      try {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) json = decoded;
      } catch (_) {}
      if (res.statusCode >= 200 && res.statusCode < 300 && json != null && json['ok'] == true) return json;
      throw ServerException(_explain(res.statusCode, json), status: res.statusCode);
    } on ServerException {
      rethrow;
    } on TimeoutException {
      throw ServerException('サーバーから返事がありません。電波のよい所で、もう一度お試しください。');
    } on HandshakeException {
      throw ServerException('安全な接続を確認できませんでした。サーバーのURLと、SSL（https）の設定を確かめてください。');
    } on TlsException {
      throw ServerException('安全な接続を確認できませんでした。サーバーのURLと、SSL（https）の設定を確かめてください。');
    } on SocketException {
      throw ServerException('サーバーにつながりません。電波と、URLを確かめてください。');
    } on HttpException {
      throw ServerException('サーバーとの通信に失敗しました。');
    } on FormatException {
      throw ServerException('サーバーからの返事を読めませんでした。');
    } finally {
      client.close(force: true);
    }
  }

  static String _explain(int status, Map<String, dynamic>? json) {
    switch (status) {
      case 401:
        return '接続キーがちがいます。サーバーの初期設定で出たキーを、もう一度確かめてください。';
      case 503:
        return 'いまは、新しく連携できません。少したってから、もう一度お試しください。';
      case 404:
        return json == null ? 'サーバーのURLが正しくないようです。' : (json['message'] as String?) ?? '見つかりませんでした。';
      case 413:
        return '送るデータが大きすぎます。';
      case 429:
        return 'アクセスが多すぎます。少したってから、もう一度お試しください。';
      default:
        if (status >= 500) return 'サーバーでエラーが起きました。少したってから、もう一度お試しください。';
        final m = json?['message'];
        return m is String && m.length < 120 ? m : 'サーバーとの通信に失敗しました（$status）。';
    }
  }

  /// お店を、サーバーに自動で作る（接続キーは、ここで初めて作られて、返ってくる）。キーは、この端末の中だけに置く。
  Future<String> register(String storeName) async {
    final r = await _call('POST', '/api/v1/register', {'name': storeName}, false);
    final k = r['key'];
    if (k is! String || !isValidServerKey(k)) throw ServerException('サーバーからの返事が正しくありません。');
    return k;
  }

  /// 接続の確認。お店の名前を返す。
  Future<String> connect() async {
    final r = await _call('POST', '/api/v1/connect');
    return (r['storeName'] as String?) ?? '';
  }

  /// スタッフの一覧を送る。新しく作られたスタッフの専用リンクのトークン（スタッフID→トークン）を返す。
  Future<Map<String, String>> putStaff(List<({String id, String name, bool active})> staff) async {
    final r = await _call('PUT', '/api/v1/staff', {
      'staff': [for (final s in staff) {'id': s.id, 'name': s.name, 'active': s.active}],
    });
    final raw = r['tokens'];
    // サーバーの言語（PHP）は、空のマップを空の配列で返すことがあるため、Map のときだけ読む。
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.key is String && e.value is String && isValidServerKey(e.value as String)) e.key as String: e.value as String,
    };
  }

  Future<String> regenerateToken(String staffId) async {
    final r = await _call('POST', '/api/v1/staff/$staffId/token');
    final t = r['token'];
    if (t is! String || !isValidServerKey(t)) throw ServerException('サーバーからの返事が正しくありません。');
    return t;
  }

  Future<void> deleteStaff(String staffId) async {
    await _call('DELETE', '/api/v1/staff/$staffId');
  }

  /// 勤怠の実績（1か月分）を、まとめて置き換える。スタッフが自分のページで見る。
  Future<void> putAttendance(String month, List<Map<String, Object?>> records) async {
    await _call('PUT', '/api/v1/attendance', {'month': month, 'records': records});
  }

  /// 勤怠の実績を、サーバーからすべて消す。
  Future<void> clearAttendance() async {
    await _call('DELETE', '/api/v1/attendance');
  }

  /// お店の名前を変える（スタッフのページに出る名前）。
  Future<void> putStoreName(String name) async {
    await _call('PUT', '/api/v1/store', {'name': name});
  }

  /// お店の場所と、打刻できる距離（GPSでの打刻）を送る。lat が null なら、GPSでの打刻をやめる。
  Future<void> putPunchLocation({double? lat, double? lng, int? radius}) async {
    await _call('PUT', '/api/v1/store/punch', lat == null ? {'enabled': false} : {'lat': lat, 'lng': lng, 'radius': radius});
  }

  /// お店に貼るQRコードの、秘密の文字列を作る（作り直すと、古いQRは使えなくなる）。
  Future<String> createQr() async {
    final r = await _call('POST', '/api/v1/store/qr', {});
    final t = r['token'];
    if (t is! String || !isValidServerKey(t)) throw ServerException('サーバーからの返事が正しくありません。');
    return t;
  }

  Future<void> disableQr() async {
    await _call('POST', '/api/v1/store/qr', {'enabled': false});
  }

  /// QRコードに入れるURL。
  Uri qrLink(String token) => base.replace(path: '${base.path}/q/$token');

  /// スタッフのページで押された、まだ取り込んでいない打刻。
  Future<List<WebPunch>> getPunches() async {
    final r = await _call('GET', '/api/v1/punches');
    final out = <WebPunch>[];
    for (final e in (r['punches'] as List?) ?? const []) {
      if (e is! Map) continue;
      final id = e['id'];
      final at = DateTime.tryParse('${e['at']}');
      final kind = e['kind'];
      if (id is int && at != null && (kind == 'in' || kind == 'out')) out.add(WebPunch(id: id, staffId: '${e['staff']}', isIn: kind == 'in', at: at.toLocal()));
    }
    return out;
  }

  Future<void> ackPunches(List<int> ids) async {
    if (ids.isEmpty) return;
    await _call('POST', '/api/v1/punches/ack', {'ids': ids});
  }

  Future<void> deletePeriod(String periodId) async {
    await _call('DELETE', '/api/v1/periods/$periodId');
  }

  Future<void> putPeriod(
    String periodId, {
    required int year,
    required int month,
    required String status,
    required String? deadline,
    required bool allowViewAll,
    required List<({int day, bool closed, String? holiday})> days,
    String? startDate, // 月をまたぐ期間（締め日が末日でないお店）の、最初の日と最後の日
    String? endDate,
    String? label, // 月ごと以外の期間の呼び名（「1/4〜1/10」）
    int? openMin, // お店の営業時間（スタッフが、出られる時間を選ぶ範囲）
    int? closeMin,
  }) async {
    await _call('PUT', '/api/v1/periods/$periodId', {
      'year': year,
      'month': month,
      'startDate': ?startDate,
      'endDate': ?endDate,
      'status': status,
      'deadline': deadline,
      'allowViewAll': allowViewAll,
      'label': ?label,
      'openMin': ?openMin,
      'closeMin': ?closeMin,
      'days': [for (final d in days) {'d': d.day, 'closed': d.closed, 'holiday': d.holiday}],
    });
  }

  /// スタッフが出した希望。スタッフID → {days: {日: 1〜3}, note, submittedAt}
  Future<List<SubmittedAvailability>> getAvailability(String periodId) async {
    final r = await _call('GET', '/api/v1/periods/$periodId/availability');
    final list = (r['submissions'] as List?) ?? const [];
    final out = <SubmittedAvailability>[];
    for (final e in list) {
      if (e is! Map) continue;
      final days = <int, int>{};
      for (final d in ((e['days'] as Map?) ?? const {}).entries) {
        final day = int.tryParse('${d.key}');
        final v = d.value;
        if (day != null && day >= 1 && day <= 31 && v is int && v >= 1 && v <= 3) days[day] = v;
      }
      final times = <int, (int, int)>{};
      for (final d in ((e['times'] as Map?) ?? const {}).entries) {
        final day = int.tryParse('${d.key}');
        final v = d.value;
        if (day != null && days.containsKey(day) && days[day] != 3 && v is List && v.length == 2 && v[0] is int && v[1] is int && v[0] >= 0 && v[0] < 1440 && v[1] > v[0] && v[1] <= 2880) {
          times[day] = (v[0] as int, v[1] as int);
        }
      }
      out.add(SubmittedAvailability(staffId: '${e['staff']}', days: days, times: times, note: '${e['note'] ?? ''}', submittedAt: '${e['submittedAt'] ?? ''}'));
    }
    return out;
  }

  Future<void> putSchedule(
    String periodId, {
    required List<({String id, String name, int start, int end, int color})> types,
    required List<({int day, String staff, String type})> assignments,
  }) async {
    await _call('PUT', '/api/v1/periods/$periodId/schedule', {
      'types': [for (final t in types) {'id': t.id, 'name': t.name, 'start': t.start, 'end': t.end, 'color': t.color}],
      'assignments': [for (final a in assignments) {'day': a.day, 'staff': a.staff, 'type': a.type}],
    });
  }
}

class SubmittedAvailability {
  SubmittedAvailability({required this.staffId, required this.days, this.times = const {}, required this.note, this.submittedAt = ''});
  final String staffId;
  final Map<int, int> days; // 日 → 1=○ 2=△ 3=×
  final Map<int, (int, int)> times; // 日 → 出られる時間帯（0時からの分）。なければ終日
  final String note;
  final String submittedAt; // サーバーでの提出日時（同じ提出かどうかを見分ける）
}

/// スタッフのページで押された打刻。
class WebPunch {
  WebPunch({required this.id, required this.staffId, required this.isIn, required this.at});
  final int id;
  final String staffId;
  final bool isIn; // true=出勤、false=退勤
  final DateTime at;
}
