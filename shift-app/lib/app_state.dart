// 端末内への保存と、画面が参照するアプリの状態。
// 個人情報（スタッフ名・希望）を外部へ送らない。保存先はアプリ専用の領域のみ。

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'server_client.dart';
import 'sample_data.dart';
import 'server_sync.dart';

class AppState extends ChangeNotifier {
  static const _key = 'app_data_v1';
  static const _brokenKey = 'app_data_broken';

  AppData data = AppData();
  String? loadError;
  bool loaded = false;

  /// サーバーの接続キーの保管場所（実際は Android の安全な領域）と、メモリ上のキー。
  KeyStore keyStore = SecureKeyStore();
  String? serverKey;
  late final ServerSync sync = ServerSync(this);

  Future<void> setServerKey(String? key) async {
    if (key == null) {
      await keyStore.delete();
    } else {
      await keyStore.write(key);
    }
    serverKey = key;
    notifyListeners();
    sync.startPunchPolling(); // つながっていれば、打刻を定期的に取り込む（つながっていなければ、止まる）
  }

  /// いまの場所を取る（お店の場所を決めるとき）。テストで差し替えられるようにしている。
  Future<({double lat, double lng})> Function() locate = defaultLocate;

  /// いまの時刻。テストで差し替えられるようにしている。
  DateTime Function() clock = DateTime.now;

  /// 店長のPINを確かめた後、しばらく（この間）は再入力を求めない。アプリを閉じると消える。
  DateTime? _managerUnlockedUntil;
  static const managerUnlockFor = Duration(minutes: 10);

  bool get managerUnlocked => _managerUnlockedUntil != null && clock().isBefore(_managerUnlockedUntil!);
  void unlockManager() => _managerUnlockedUntil = clock().add(managerUnlockFor);
  void lockManager() => _managerUnlockedUntil = null;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        data = AppData.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
      } catch (_) {
        // 壊れたデータは消さずに別名で残し、新しく始める。
        await prefs.setString(_brokenKey, raw);
        data = AppData();
        loadError = '保存データを読み込めませんでした。新しく始めます（元のデータは端末内に残しています）。';
      }
    }
    serverKey = await keyStore.read();
    loaded = true;
    notifyListeners();
    sync.touch().then((_) => notifyListeners()); // つながっていれば、最後の接続日を新しくする
    sync.startPunchPolling();
    cleanupSamples();
  }

  /// 以前の版の「見本の過去シフト」が残っていれば、消す（サーバーの分も）。なければ、何もしない。
  Future<void> cleanupSamples({ServerSync? via}) async {
    if (!data.periods.any(isSamplePeriod) && !data.records.any(isSampleRecord)) return;
    late List<String> ids;
    await update((d) => ids = removeSampleData(d));
    try {
      await (via ?? sync).removePeriods(ids);
    } catch (_) {
      // サーバーに届かなかったときは、あきらめる（サーバーの見本は、90日つながらなければ自動で消える）
    }
  }

  @override
  void dispose() {
    sync.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(data.toJson()));
  }

  /// データを変更して保存し、画面を更新する。
  Future<void> update(void Function(AppData d) change) async {
    change(data);
    notifyListeners();
    await save();
    sync.scheduleAutoPush();
  }

  /// 画面に出している月（年, 月）。なければ、いつもの「次に作る月」。アプリを開き直すと、戻る。
  (int, int)? viewLabel;

  /// 今日を含む期間の、終わる月。
  (int, int) get todayLabel => periodLabelOf(data.store?.closingDay ?? 0, clock());

  /// いつもの「次に作る月」。
  (int, int) get defaultLabel {
    final (y, m) = todayLabel;
    final n = DateTime(y, m + 1, 1);
    return (n.year, n.month);
  }

  /// いま画面に出している月。
  (int, int) get shownLabel => viewLabel ?? defaultLabel;

  /// 切り替えられる月（古い順）：作ったシフトが残る過去の月・今の期間・3か月先まで。
  List<(int, int)> navLabels() {
    final (cy, cm) = todayLabel;
    final set = <int>{};
    for (var i = 0; i <= 3; i++) {
      final d = DateTime(cy, cm + i, 1);
      set.add(d.year * 100 + d.month);
    }
    for (final p in data.periods) {
      final past = p.year * 100 + p.month < cy * 100 + cm;
      if (past && (p.status != PeriodStatus.collecting || p.assignments.isNotEmpty)) set.add(p.year * 100 + p.month);
    }
    final l = set.toList()..sort();
    return [for (final k in l) (k ~/ 100, k % 100)];
  }

  bool canMoveView(int delta) {
    final l = navLabels();
    final i = l.indexOf(shownLabel);
    if (i < 0) return false;
    return i + delta >= 0 && i + delta < l.length;
  }

  void moveView(int delta) {
    if (!canMoveView(delta)) return;
    final l = navLabels();
    final t = l[l.indexOf(shownLabel) + delta];
    viewLabel = t == defaultLabel ? null : t;
    notifyListeners();
  }

  void showLabel(int year, int month) {
    viewLabel = (year, month) == defaultLabel ? null : (year, month);
    notifyListeners();
  }

  /// 終わった期間か（見るだけ。直せない）。
  bool isPastPeriod(Period p) {
    final t = clock();
    return p.end.isBefore(DateTime(t.year, t.month, t.day));
  }

  /// 画面に出している月の期間を取得（なければ作る）。
  /// 何も選んでいなければ、今の期間の次の期間（例：20日締めで 12/7 なら、12/21〜1/20）。
  Period currentPeriod() {
    final now = clock();
    final closing = data.store?.closingDay ?? 0;
    final (vy, vm) = shownLabel;
    final nextLabel = DateTime(vy, vm, 1);
    for (final p in data.periods) {
      if (p.year == nextLabel.year && p.month == nextLabel.month) return p;
    }
    final p = Period(id: data.newId('p'), year: nextLabel.year, month: nextLabel.month, closingDay: closing);
    // 提出期限を、今の期間の締め日の◯日前に、自動で入れる（もう過ぎていれば入れない）。
    final before = data.store?.deadlineDaysBefore;
    if (before != null) {
      final prev = DateTime(nextLabel.year, nextLabel.month - 1, 1);
      final curEnd = periodRange(closing, prev.year, prev.month).$2;
      final dl = DateTime(curEnd.year, curEnd.month, curEnd.day - before);
      final today = DateTime(now.year, now.month, now.day);
      if (!dl.isBefore(today)) {
        p.deadline = dl;
        p.deadlineAuto = true;
      }
    }
    data.periods.add(p);
    save();
    return p;
  }

  /// 締め日・提出期限の設定を変えたあと、まだ何も入っていない期間を作り直す
  /// （希望や、作ったシフトが入っている期間は、そのまま残す）。
  Future<void> applyPeriodSettings() => update((d) {
        d.periods.removeWhere((p) =>
            p.status == PeriodStatus.collecting && p.availability.isEmpty && p.submitted.isEmpty && p.assignments.isEmpty);
      });

  /// 出勤中（退勤をまだ打刻していない）の記録。
  TimeRecord? openRecordOf(String staffId) {
    for (final r in data.records.reversed) {
      if (r.staffId == staffId && r.outAt == null) return r;
    }
    return null;
  }

  /// 出勤を打刻する。すでに出勤中なら何もしない（二重打刻を防ぐ）。
  Future<TimeRecord?> punchIn(String staffId) async {
    if (openRecordOf(staffId) != null) return null;
    final r = TimeRecord(id: data.newId('r'), staffId: staffId, inAt: floorSecond(clock()));
    await update((d) => d.records.add(r));
    return r;
  }

  /// 退勤を打刻する。出勤中でなければ何もしない。
  Future<TimeRecord?> punchOut(String staffId) async {
    final r = openRecordOf(staffId);
    if (r == null) return null;
    await update((_) => r.outAt = floorSecond(clock()));
    return r;
  }

  /// 打刻を店長が直す。直した内容は履歴に残す。
  Future<void> editRecord(TimeRecord r, {required DateTime inAt, DateTime? outAt, required String reason}) async {
    final before = '${_fmt(r.inAt)}〜${r.outAt == null ? '（退勤なし）' : _fmt(r.outAt!)}';
    final after = '${_fmt(inAt)}〜${outAt == null ? '（退勤なし）' : _fmt(outAt)}';
    await update((d) {
      r
        ..inAt = inAt
        ..outAt = outAt
        ..edited = true;
      d.editLog.add(EditLogEntry(at: clock(), staffId: r.staffId, text: '直した：$before → $after　理由：${cleanText(reason, max: 40)}'));
    });
  }

  /// 打刻を足す（打刻を忘れた日など）。
  Future<void> addRecord(String staffId, {required DateTime inAt, DateTime? outAt, required String reason}) async {
    await update((d) {
      d.records.add(TimeRecord(id: d.newId('r'), staffId: staffId, inAt: inAt, outAt: outAt, edited: true));
      d.editLog.add(EditLogEntry(
          at: clock(), staffId: staffId, text: '足した：${_fmt(inAt)}〜${outAt == null ? '（退勤なし）' : _fmt(outAt)}　理由：${cleanText(reason, max: 40)}'));
    });
  }

  Future<void> deleteRecord(TimeRecord r, {required String reason}) async {
    await update((d) {
      d.records.remove(r);
      d.editLog.add(EditLogEntry(
          at: clock(), staffId: r.staffId, text: '消した：${_fmt(r.inAt)}〜${r.outAt == null ? '（退勤なし）' : _fmt(r.outAt!)}　理由：${cleanText(reason, max: 40)}'));
    });
  }

  static DateTime floorSecond(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);

  static String _fmt(DateTime t) =>
      '${t.month}/${t.day} ${t.hour}:${t.minute.toString().padLeft(2, '0')}';

  /// すべてのデータを消す（設定画面から）。
  Future<void> resetAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    await prefs.remove(_brokenKey);
    try {
      await keyStore.delete();
    } catch (_) {}
    serverKey = null;
    data = AppData();
    notifyListeners();
  }
}

/// 端末のGPSで、いまの場所を取る。許可がないときは、日本語の説明で失敗する。
Future<({double lat, double lng})> defaultLocate() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw ServerException('端末の位置情報が、オフです。設定で、オンにしてください。');
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
  if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
    throw ServerException('位置情報が許可されていません。端末の設定で、このアプリの位置情報を許可してください。');
  }
  final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)));
  return (lat: pos.latitude, lng: pos.longitude);
}
