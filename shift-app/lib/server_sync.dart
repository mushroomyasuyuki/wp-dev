// アプリとサーバーのやりとり。端末のデータの「正」は端末側にあり、サーバーには、スタッフのページに必要な分だけを送る。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'app_state.dart';
import 'attendance.dart';
import 'holidays.dart';
import 'models.dart';
import 'scheduler.dart';
import 'server_client.dart';

/// 接続キーの保管場所。実際のアプリでは Android の安全な領域（Keystore）を使う。
abstract class KeyStore {
  Future<String?> read();
  Future<void> write(String key);
  Future<void> delete();
}

class SecureKeyStore implements KeyStore {
  static const _name = 'server_key_v1';
  final _s = const FlutterSecureStorage();

  @override
  Future<String?> read() async {
    try {
      return await _s.read(key: _name);
    } catch (_) {
      return null; // 読めなければ、未接続として扱う
    }
  }

  @override
  Future<void> write(String key) => _s.write(key: _name, value: key);

  @override
  Future<void> delete() => _s.delete(key: _name);
}

/// テスト用（メモリの中だけ）。
class MemoryKeyStore implements KeyStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String key) async => value = key;
  @override
  Future<void> delete() async => value = null;
}

class ServerSync {
  ServerSync(this.state, {this.allowHttpForTests = false});
  final AppState state;
  final bool allowHttpForTests;

  AppData get _d => state.data;

  /// つながっているときの通信相手。未接続なら null。
  ServerClient? get client {
    final url = _d.serverUrl;
    final key = state.serverKey;
    if (url == null || key == null) return null;
    final base = normalizeServerUrl(url, allowHttp: allowHttpForTests);
    if (base == null) return null;
    return ServerClient(base, key, allowHttp: allowHttpForTests);
  }

  bool get connected => client != null;

  /// URLと接続キーを確かめて、保存する。成功したら、サーバー側のお店の名前を返す。
  Future<String> connect(String urlInput, String keyInput) async {
    final base = normalizeServerUrl(urlInput, allowHttp: allowHttpForTests);
    if (base == null) {
      throw ServerException('サーバーのURLの形がちがいます。「https://」から始まるURLを入れてください。');
    }
    final key = keyInput.trim();
    if (!isValidServerKey(key)) {
      throw ServerException('接続キーの形がちがいます。サーバーの初期設定で出た、43文字のキーを貼り付けてください。');
    }
    final name = await ServerClient(base, key, allowHttp: allowHttpForTests).connect();
    await state.setServerKey(key);
    await state.update((d) => d.serverUrl = base.toString());
    return name;
  }

  /// サーバーが、90日つながらなかったために、データを消したとき、true（設定画面で、お知らせを出す）。
  bool expired = false;

  /// はじめてスタッフにリンクを送るとき：サーバーに、お店を自動で作って、つなぐ（同意を得たあとに呼ぶ）。
  /// つなぐ先は、開発元のサーバー。接続キーは、サーバーから返ってきて、この端末の安全な領域にだけ保存する。
  Future<void> autoConnect({String? serverUrl}) async {
    final base = normalizeServerUrl(serverUrl ?? defaultServerUrl, allowHttp: allowHttpForTests)!;
    final name = (_d.store?.name.trim().isEmpty ?? true) ? 'お店' : _d.store!.name.trim();
    final key = await ServerClient(base, '', allowHttp: allowHttpForTests).register(name);
    await ServerClient(base, key, allowHttp: allowHttpForTests).connect();
    await state.setServerKey(key);
    await state.update((d) {
      d.serverUrl = base.toString();
    });
    expired = false;
    await syncStaff();
  }

  /// アプリを開いたときに、そっと接続を確かめる（最後の接続日が新しくなる）。
  /// サーバーのデータが、期限で消えていたときは、接続の記録を消して、お知らせを出す。
  Future<void> touch() async {
    final c = client;
    if (c == null) return;
    try {
      await c.connect();
      await pullPunches();
      await autoPush();
    } on ServerException catch (e) {
      if (e.status == 401) {
        expired = true;
        await disconnect();
      }
    } catch (_) {
      // 電波がないときなどは、何もしない
    }
  }

  /// お店の場所と、打刻できる距離を、サーバーに送る（GPSでの打刻を使う）。
  Future<void> setPunchLocation(double lat, double lng, int radius) async {
    final c = client;
    if (c == null) throw ServerException('サーバーにつながっていません。');
    await c.putPunchLocation(lat: lat, lng: lng, radius: radius);
    await state.update((d) {
      d.store!
        ..punchLat = lat
        ..punchLng = lng
        ..punchRadius = radius;
    });
  }

  /// お店の名前が変わったとき、スタッフのページの名前も直す（つながっていないときは、何もしない）。
  Future<void> syncStoreName() async {
    final c = client;
    final name = _d.store?.name.trim() ?? '';
    if (c == null || name.isEmpty) return;
    await c.putStoreName(name);
  }

  Future<void> disablePunchLocation() async {
    final c = client;
    if (c == null) throw ServerException('サーバーにつながっていません。');
    await c.putPunchLocation();
    await state.update((d) {
      d.store!
        ..punchLat = null
        ..punchLng = null;
    });
  }

  /// QRコードを作る（作り直すと、古いQRは使えなくなる）。QRに入れるURLを返す。
  Future<Uri> createQr() async {
    final c = client;
    if (c == null) throw ServerException('サーバーにつながっていません。');
    final t = await c.createQr();
    await state.update((d) => d.qrToken = t);
    return c.qrLink(t);
  }

  Future<void> disableQr() async {
    final c = client;
    if (c == null) throw ServerException('サーバーにつながっていません。');
    await c.disableQr();
    await state.update((d) => d.qrToken = null);
  }

  Uri? get qrUrl {
    final c = client;
    final t = _d.qrToken;
    if (c == null || t == null) return null;
    return c.qrLink(t);
  }

  /// スタッフのページで押された打刻を、アプリの打刻の記録に取り込む。取り込んだ件数を返す。
  /// 出勤は新しい記録を作り、退勤は、いま出勤中の記録に入れる（出勤中でない退勤は、無視する）。
  Future<int> pullPunches() async {
    final c = client;
    if (c == null) return 0;
    final list = await c.getPunches();
    if (list.isEmpty) return 0;
    var n = 0;
    await state.update((d) {
      for (final p in list) {
        if (d.staffById(p.staffId) == null) continue;
        if (p.isIn) {
          d.records.add(TimeRecord(id: d.newId('r'), staffId: p.staffId, inAt: p.at));
          n++;
        } else {
          TimeRecord? open;
          for (final r in d.records.reversed) {
            if (r.staffId == p.staffId && r.outAt == null) {
              open = r;
              break;
            }
          }
          if (open != null && !p.at.isBefore(open.inAt)) {
            open.outAt = p.at;
            n++;
          }
        }
      }
    });
    await c.ackPunches([for (final p in list) p.id]);
    return n;
  }

  /// 接続をやめる。端末にあるキーと、専用リンクの記録を消す（サーバー側のデータは、そのまま残る）。
  Future<void> disconnect() async {
    await state.setServerKey(null);
    await state.update((d) {
      d.serverUrl = null;
      d.staffTokens.clear();
    });
  }

  /// スタッフの一覧を送り、新しく作られた専用リンクのトークンを受け取って保存する。
  Future<void> syncStaff() async {
    final c = client;
    if (c == null) return;
    final tokens = await c.putStaff([for (final s in _d.staff) (id: s.id, name: s.name, active: s.active)]);
    if (tokens.isNotEmpty) {
      await state.update((d) => d.staffTokens.addAll(tokens));
    }
    // サーバーには、すでにいるのに、この端末にリンクの記録がない人（端末を入れ替えた、アプリを入れ直した、など）。
    // そのままだと、リンクが出ないので、新しいリンクを作り直す。（前のリンクは、使えなくなる）
    final missing = [
      for (final s in _d.staff)
        if (s.active && _d.staffTokens[s.id] == null) s.id,
    ];
    for (final id in missing) {
      final t = await c.regenerateToken(id);
      await state.update((d) => d.staffTokens[id] = t);
    }
  }

  /// 見本などを消すとき、サーバーからも、その月を消す（つながっていなければ、何もしない）。
  Future<void> removePeriods(List<String> ids) async {
    final c = client;
    for (final id in ids) {
      _sent.remove(id);
      if (c != null) {
        try {
          await c.deletePeriod(id);
        } on ServerException catch (e) {
          if (e.status != 404) rethrow;
        }
      }
    }
  }

  Future<void> removeStaff(String staffId) async {
    final c = client;
    await state.update((d) => d.staffTokens.remove(staffId));
    if (c != null) await c.deleteStaff(staffId);
  }

  Future<void> regenerateLink(String staffId) async {
    final c = client;
    if (c == null) throw ServerException('サーバーにつながっていません。');
    final t = await c.regenerateToken(staffId);
    await state.update((d) => d.staffTokens[staffId] = t);
  }

  /// スタッフに送るリンク。未接続や、まだトークンがないスタッフは null。
  Uri? linkFor(String staffId) {
    final c = client;
    final t = _d.staffTokens[staffId];
    if (c == null || t == null) return null;
    return c.staffLink(t);
  }

  /// 月の情報（休業日・祝日・締切）を送る。確定済みなら published、それ以外は collecting（希望の受付中）。
  Future<void> syncPeriod(Period p) async {
    final c = client;
    if (c == null) return;
    await c.putPeriod(
      p.id,
      year: p.year,
      month: p.month,
      startDate: p.supportsServer ? null : _ymd(p.start),
      endDate: p.supportsServer ? null : _ymd(p.end),
      status: p.status == PeriodStatus.published ? 'published' : 'collecting',
      deadline: p.deadline == null ? null : _ymd(p.deadline!),
      allowViewAll: _d.allowStaffViewAll,
      label: p.isCustom ? p.label : null,
      openMin: _d.store?.openMin,
      closeMin: _d.store?.closeMin,
      days: [
        for (var day = 1; day <= p.length; day++)
          (day: day, closed: isClosed(_d, p, day), holiday: holidayName(p.date(day))),
      ],
    );
    if (!p.serverSynced) {
      p.serverSynced = true;
      await state.update((_) {});
    }
  }

  // ---- 変更の自動送信 ----

  final Map<String, String> _sentAtt = {}; // 年月 -> 最後にサーバーへ送った勤怠の実績の印
  final Map<String, String> _sent = {}; // 期間ID -> 最後にサーバーへ送った内容の印
  String? _sentStaff;
  Timer? _timer;
  int _retries = 0;

  /// 送る内容の印（前回と同じなら、送らない）。
  String _periodSig(Period p) => jsonEncode([
        p.status.name,
        p.supportsServer ? null : _ymd(p.start),
        p.supportsServer ? null : _ymd(p.end),
        p.deadline == null ? null : _ymd(p.deadline!),
        _d.allowStaffViewAll,
        [_d.store?.openMin, _d.store?.closeMin, p.isCustom ? p.label : null],
        [for (var day = 1; day <= p.length; day++) [isClosed(_d, p, day), holidayName(p.date(day))]],
        if (p.status == PeriodStatus.published) ...[
          [for (final t in _d.shiftTypes) [t.id, t.name, t.startMin, t.endMin, t.colorIndex]],
          ([for (final a in p.assignments) [a.day, a.staffId, a.shiftTypeId]]..sort((a, b) => '$a'.compareTo('$b'))),
        ],
      ]);

  String get _staffSig => jsonEncode([for (final s in _d.staff) [s.id, s.name, s.active]]);

  /// 変更から少し待って（続けた操作をまとめて）、サーバーに送る。つながっていないときは、何もしない。
  void scheduleAutoPush() {
    if (!autoPushEnabled || !connected) return;
    _timer?.cancel();
    _timer = Timer(autoPushDelay, () => autoPush());
  }

  bool autoPushEnabled = true;
  Duration autoPushDelay = const Duration(seconds: 3);

  /// 一度でもスタッフのページに送った月と、スタッフの一覧のうち、サーバーと違うものを送る。
  /// 通信できなかったときは、少し後で、また試す（最大5回。次に何かを変えたときや、アプリを開いたときにも試す）。
  Future<void> autoPush() async {
    final c = client;
    if (c == null) return;
    try {
      final staff = _staffSig;
      if (_sentStaff != staff) {
        await syncStaff();
        _sentStaff = staff;
      }
      for (final p in List<Period>.of(_d.periods)) {
        // つないだあとに、確定済みでまだ送っていない月（過去も）は、送る（スタッフが過去のシフトも見られる）
        if (!p.serverSynced && p.status != PeriodStatus.published) continue;
        final sig = _periodSig(p);
        if (_sent[p.id] == sig) continue;
        if (p.status == PeriodStatus.published) {
          await publish(p);
        } else {
          await syncPeriod(p);
        }
        _sent[p.id] = sig;
      }
      await _pushAttendance(c);
      _retries = 0;
    } on ServerException catch (e) {
      if (e.status == 401) return; // 接続が消えている（touch が、お知らせを出す）
      _retry();
    } catch (_) {
      _retry();
    }
  }

  /// 勤怠の実績を、今の月から12か月前まで、月ごとに送る（前回と同じ月は送らない）。
  Future<void> _pushAttendance(ServerClient c) async {
    final now = state.clock();
    for (var i = 0; i <= 12; i++) {
      final first = DateTime(now.year, now.month - i);
      final key = '${first.year}-${first.month.toString().padLeft(2, '0')}';
      final records = attendanceRecords(_d, first.year, first.month, now);
      final sig = jsonEncode(records);
      if (_sentAtt[key] == sig || (records.isEmpty && !_sentAtt.containsKey(key))) continue;
      await c.putAttendance(key, records);
      _sentAtt[key] = sig;
    }
  }

  void _retry() {
    if (_retries >= 5) return;
    _retries++;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 60), () => autoPush());
  }

  void dispose() {
    _timer?.cancel();
    _pollTimer?.cancel();
  }

  Timer? _pollTimer;

  /// アプリを開いている間、1分ごとに、スタッフのページで押された打刻を取り込む。
  /// 取り込むと、実績が自動で送り直され、スタッフのページが「確認済み」になる。つながっていなければ、何もしない。
  void startPunchPolling({Duration every = const Duration(minutes: 1)}) {
    _pollTimer?.cancel();
    if (!autoPushEnabled || !connected) {
      _pollTimer = null;
      return;
    }
    Future<void> tick() async {
      if (!connected) return;
      try {
        await pullPunches();
        await pullAllAvailability();
      } catch (_) {}
    }

    tick();
    _pollTimer = Timer.periodic(every, (_) => tick());
  }

  /// 画面の下に出すお知らせ（自動の取り込みなど）。アプリが設定する。
  void Function(String text)? notify;

  /// スタッフがサーバーで出した希望を、取り込む。取り込んだ人数を返す。
  /// その人の希望は、サーバーの内容に置き換わる。
  /// [onlyNew] が true なら、前回と同じ提出（提出日時が同じ）は取り込まない。
  /// 店長が手で直した内容は、スタッフが出し直すまで、残る。
  Future<int> pullAvailability(Period p, {bool onlyNew = false}) async {
    final c = client;
    if (c == null) throw ServerException('サーバーにつながっていません。');
    final subs = await c.getAvailability(p.id);
    final replaced = <String>[]; // 店長が入れていた内容を、置き換えた人
    final fresh = <String>[];
    await state.update((d) {
      for (final s in subs) {
        final staff = d.staffById(s.staffId);
        if (staff == null) continue;
        if (onlyNew && s.submittedAt.isNotEmpty && p.pulledAt[s.staffId] == s.submittedAt) continue;
        final before = p.availability[s.staffId];
        final newDays = {for (final e in s.days.entries) if (e.key <= p.length) e.key: Avail.values[e.value - 1]};
        final newTimes = {for (final e in s.times.entries) if (e.key <= p.length && newDays[e.key] != null && newDays[e.key] != Avail.ng) e.key: e.value};
        final changed = before != null && before.isNotEmpty && (!_sameDays(before, newDays) || !_sameTimes(p.availTimes[s.staffId] ?? const {}, newTimes));
        p.availability[s.staffId] = newDays;
        p.availTimes[s.staffId] = newTimes;
        p.submitted.add(s.staffId);
        if (s.submittedAt.isNotEmpty) p.pulledAt[s.staffId] = s.submittedAt;
        final note = cleanText(s.note, max: 200);
        if (note.isEmpty) {
          p.notes.remove(s.staffId);
        } else {
          p.notes[s.staffId] = note;
        }
        (changed ? replaced : fresh).add(staff.name);
      }
    });
    final all = [...fresh, ...replaced];
    if (onlyNew && all.isNotEmpty) {
      final names = all.length <= 3 ? all.map((n) => '$nさん').join('、') : '${all.length}人';
      notify?.call('$namesの希望を取り込みました${replaced.isEmpty ? '' : '（店長が入れた内容は、置き換わりました）'}');
    }
    return all.length;
  }

  bool _sameDays(Map<int, Avail> a, Map<int, Avail> b) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
  bool _sameTimes(Map<int, (int, int)> a, Map<int, (int, int)> b) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  /// 受付中・作成中の月（終わった月は除く）の希望を、すべて取り込む。通信できなくても、何も出さない。
  Future<void> pullAllAvailability() async {
    if (client == null) return;
    for (final p in List<Period>.of(_d.periods)) {
      if (!p.serverSynced || p.status == PeriodStatus.published || state.isPastPeriod(p)) continue;
      try {
        await pullAvailability(p, onlyNew: true);
      } catch (_) {}
    }
  }

  /// 確定したシフトを、スタッフのページに公開する。
  Future<void> publish(Period p) async {
    final c = client;
    if (c == null) return;
    await syncStaff();
    await syncPeriod(p);
    await c.putSchedule(
      p.id,
      types: [for (final t in _d.shiftTypes) (id: t.id, name: t.name, start: t.startMin % 1440, end: t.endMin % 1440, color: t.colorIndex % 4)],
      assignments: [
        for (final a in p.assignments)
          if (_d.staffById(a.staffId) != null && _d.staffById(a.staffId)!.active && _d.typeById(a.shiftTypeId) != null)
            (day: a.day, staff: a.staffId, type: a.shiftTypeId),
      ],
    );
  }

  /// サーバーに送る、1か月分の勤怠の実績（スタッフごとの、出勤・退勤・実働時間。時給などは入れない）。
  static List<Map<String, Object?>> attendanceRecords(AppData d, int year, int month, DateTime now) {
    String ymdhm(DateTime t) => '${_ymd(t)} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final out = <Map<String, Object?>>[];
    for (final a in monthAttendance(d, year, month, now)) {
      if (a.staff == null) continue;
      // 丸めた時刻（勤怠の画面と同じ）。丸めで月をまたぐときは、打刻のままの時刻にする。
      final inT = a.roundedIn.month == a.date.month ? a.roundedIn : a.record.inAt;
      out.add({
        'id': a.record.id,
        'staff': a.staff!.id,
        'in': ymdhm(inT),
        'out': a.forgotOut || a.stillWorking || a.roundedOut == null ? null : ymdhm(a.roundedOut!),
        'workMin': a.forgotOut || a.stillWorking ? 0 : a.workMin.clamp(0, 1440),
        'state': a.forgotOut ? 'forgot' : (a.stillWorking ? 'working' : 'ok'),
      });
    }
    return out;
  }

  static String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
