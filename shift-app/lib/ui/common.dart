import 'package:flutter/material.dart';

import '../app_state.dart';
import '../holidays.dart';
import '../models.dart';

/// 色（設計のワイヤーと同じ値）。
class C {
  static const ink = Color(0xFF1B2430);
  static const muted = Color(0xFF5B6675);
  static const sub = Color(0xFF3F4A58);
  static const bg = Color(0xFFF4F6F8);
  static const line = Color(0xFFD9DEE5);
  static const soft = Color(0xFFE6EAEF);
  static const accent = Color(0xFF0E5E6F);
  static const accentSoft = Color(0xFFE1F0F3);
  static const okText = Color(0xFF155B38);
  static const okBg = Color(0xFFE3F1E9);
  static const warnText = Color(0xFF6B4500);
  static const warnBg = Color(0xFFFFF2D6);
  static const badText = Color(0xFF8C1D18);
  static const badBg = Color(0xFFFDE7E5);
  static const bad = Color(0xFFB3261E);
}

/// 区分の色（文字と組み合わせて使う。色だけで区別しない）。
const typePalette = [
  (Color(0xFFE1F0F3), Color(0xFF0B4E5C), Color(0xFF0E5E6F)),
  (Color(0xFFE9E4F5), Color(0xFF3E3270), Color(0xFF5B4B9A)),
  (Color(0xFFFDEBDD), Color(0xFF7A3B0C), Color(0xFFC26A1B)),
  (Color(0xFFE2ECFA), Color(0xFF1F3F75), Color(0xFF2F5FA8)),
];

(Color, Color, Color) typeColors(ShiftType? t) => typePalette[(t?.colorIndex ?? 0) % typePalette.length];

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: C.accent, primary: C.accent, surface: Colors.white),
    scaffoldBackgroundColor: C.bg,
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: C.bg,
      foregroundColor: C.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.ink),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 46),
        foregroundColor: C.accent,
        side: const BorderSide(color: C.accent),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF9AA5B3))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF9AA5B3))),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    ),
  );
}

/// 画面ツリーにアプリの状態を渡す。
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.border, this.color});
  final Widget child;
  final EdgeInsets padding;
  final Color? border;
  final Color? color;

  // Material で包むと、中の ListTile や InkWell のタップ表示が正しく見える。
  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: Material(
          color: color ?? Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: border ?? C.line, width: border == null ? 1 : 2),
          ),
          child: Padding(padding: padding, child: child),
        ),
      );
}

class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.kind = NoticeKind.warn});
  final String text;
  final NoticeKind kind;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (kind) {
      NoticeKind.warn => (C.warnBg, C.warnText),
      NoticeKind.info => (C.accentSoft, const Color(0xFF0B4E5C)),
      NoticeKind.bad => (C.badBg, C.badText),
      NoticeKind.ok => (C.okBg, C.okText),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(text, style: TextStyle(fontSize: 13, height: 1.6, color: fg)),
    );
  }
}

enum NoticeKind { warn, info, bad, ok }

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.bg = C.soft, this.fg = C.sub});
  final String text;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: fg)),
      );
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 6, top: 4),
        child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: C.ink)),
      );
}

/// 日曜はじまりの月カレンダーの並び（空欄は null）。
List<int?> monthCells(Period p) {
  final first = p.date(1).weekday % 7; // 日曜=0
  final cells = <int?>[for (var i = 0; i < first; i++) null, for (var d = 1; d <= p.length; d++) d];
  while (cells.length % 7 != 0) {
    cells.add(null);
  }
  return cells;
}

const sundayFirstLabels = ['日', '月', '火', '水', '木', '金', '土'];

/// 土日の色（日本のカレンダーの慣習：土曜は青、日曜は赤）。文字の色と、薄い背景色。
const satText = Color(0xFF1F5FA8);
const satBg = Color(0xFFEEF4FF);
const sunText = Color(0xFFC0392B);
const sunBg = Color(0xFFFFF1F0);

/// DateTime.weekday（1=月 … 7=日）に応じた文字色。平日は ink。
Color weekdayTextColor(int weekday, {Color normal = C.ink}) =>
    weekday == DateTime.saturday ? satText : (weekday == DateTime.sunday ? sunText : normal);

/// 土日の薄い背景色。平日は null。
Color? weekendBg(int weekday) =>
    weekday == DateTime.saturday ? satBg : (weekday == DateTime.sunday ? sunBg : null);

/// 日付の文字色：日曜と祝日は赤、土曜は青（祝日の土曜は赤を優先）。
Color dateTextColor(DateTime date, {Color normal = C.ink}) =>
    isHoliday(date) ? sunText : weekdayTextColor(date.weekday, normal: normal);

/// 日付の薄い背景色：日曜と祝日は赤系、土曜は青系。平日は null。
Color? dateBg(DateTime date) => isHoliday(date) ? sunBg : weekendBg(date.weekday);

Widget weekdayHeader() => Row(
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Center(
              child: Text(
                sundayFirstLabels[i],
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: i == 0 || i == 6 ? FontWeight.w700 : FontWeight.w400,
                  color: i == 0 ? sunText : (i == 6 ? satText : C.muted),
                ),
              ),
            ),
          ),
      ],
    );

Future<bool> confirmDialog(BuildContext context, String title, String body, {String ok = 'はい', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      content: Text(body, style: const TextStyle(height: 1.6)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('やめる')),
        TextButton(
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok, style: TextStyle(color: danger ? C.bad : C.accent, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// アプリ全体で使う、画面下のお知らせの出し先（自動の取り込みなど、画面を持たない処理から出す）。
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

void toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
}
