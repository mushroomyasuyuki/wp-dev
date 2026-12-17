import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 表示する言語の設定。「自動」は端末の言語に合わせる（日本語以外は英語）。
enum LangSetting { auto, ja, en }

/// アプリの表示言語。日本語と英語の2つに対応する。
class AppLang extends ChangeNotifier {
  static const _key = 'lang_setting';

  LangSetting _setting = LangSetting.auto;

  /// 起動直後（設定を読む前）とテストでは、日本語で表示する。
  bool _isJa = true;

  LangSetting get setting => _setting;
  bool get isJa => _isJa;

  /// 保存された設定を読み、端末の言語の変更も見張る。
  Future<void> load() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(_key);
      _setting = LangSetting.values.firstWhere(
        (e) => e.name == v,
        orElse: () => LangSetting.auto,
      );
    } catch (_) {
      _setting = LangSetting.auto;
    }
    final prev = PlatformDispatcher.instance.onLocaleChanged;
    PlatformDispatcher.instance.onLocaleChanged = () {
      prev?.call();
      _resolve();
    };
    _resolve();
  }

  Future<void> set(LangSetting s) async {
    _setting = s;
    try {
      await (await SharedPreferences.getInstance()).setString(_key, s.name);
    } catch (_) {}
    _resolve();
  }

  /// 端末の言語が日本語かどうか（「自動」のときに使う）。
  @visibleForTesting
  static bool deviceIsJa(List<String> languageCodes) =>
      languageCodes.isNotEmpty && languageCodes.first == 'ja';

  void _resolve() {
    final ja = switch (_setting) {
      LangSetting.ja => true,
      LangSetting.en => false,
      LangSetting.auto => deviceIsJa(
        PlatformDispatcher.instance.locales.map((l) => l.languageCode).toList(),
      ),
    };
    if (ja != _isJa) {
      _isJa = ja;
      notifyListeners();
    }
  }

  /// テスト用：表示言語を直接切り替える。
  @visibleForTesting
  void debugSetJa(bool ja) {
    _isJa = ja;
    notifyListeners();
  }
}

final appLang = AppLang();

/// 日本語で表示しているか。
bool get isJa => appLang.isJa;

/// 表示中の言語に合わせて、日本語か英語の文字を返す。
String tr(String ja, String en) => appLang.isJa ? ja : en;

/// アプリ名（画面の中で使う）。
String get appName => tr('名刺まるっと', 'Marutto');
