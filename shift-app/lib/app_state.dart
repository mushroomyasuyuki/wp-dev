// 端末内への保存と、画面が参照するアプリの状態。
// 個人情報（スタッフ名・希望）を外部へ送らない。保存先はアプリ専用の領域のみ。

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class AppState extends ChangeNotifier {
  static const _key = 'app_data_v1';
  static const _brokenKey = 'app_data_broken';

  AppData data = AppData();
  String? loadError;
  bool loaded = false;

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
    loaded = true;
    notifyListeners();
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
  }

  /// 次の月の期を取得（なければ作る）。
  Period currentPeriod() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1, 1);
    for (final p in data.periods) {
      if (p.year == next.year && p.month == next.month) return p;
    }
    final p = Period(id: data.newId('p'), year: next.year, month: next.month);
    data.periods.add(p);
    save();
    return p;
  }

  /// すべてのデータを消す（設定画面から）。
  Future<void> resetAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    await prefs.remove(_brokenKey);
    data = AppData();
    notifyListeners();
  }
}
