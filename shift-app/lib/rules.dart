// 法令に関わる目安のチェックと、表示用の小さな関数（設計書 §20.5）。

import 'models.dart';

/// 労働基準法の休憩の目安：6時間を超えると45分以上、8時間を超えると60分以上。
/// 休憩を除いた労働時間（実働）で判定する。
int requiredBreakMin(int spanMin, int breakMin) {
  final work = spanMin - breakMin;
  if (work > 8 * 60) return 60;
  if (work > 6 * 60) return 45;
  return 0;
}

/// 休憩が足りないときの説明。足りていれば null。
String? breakWarning(ShiftType t) {
  final need = requiredBreakMin(t.spanMin, t.breakMin);
  if (t.breakMin >= need) return null;
  final hours = need == 60 ? '8時間' : '6時間';
  return '働く時間が$hoursを超えるので、$need分以上の休憩が必要です。';
}

/// 休憩を法定の目安に合わせたときの分。
int suggestedBreakMin(ShiftType t) {
  // 休憩を増やすと実働が減り、必要な休憩が変わることがあるため、
  // 今の値以上で、条件を満たす最小の値（今の値・45分・60分のいずれか）を選ぶ。
  for (final b in [t.breakMin, 45, 60]) {
    if (b >= t.breakMin && b >= requiredBreakMin(t.spanMin, b)) return b;
  }
  return 60;
}

String hhmm(int minutes) {
  final m = minutes % (24 * 60);
  return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}';
}

/// "9:00" や "21:30" を分に変換する。不正なら null。
int? parseHhmm(String s) {
  final m = RegExp(r'^\s*(\d{1,2})[:：](\d{2})\s*$').firstMatch(s);
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return null;
  return h * 60 + mi;
}

String durationLabel(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '$h時間' : '$h時間$m分';
}

const weekdayLabels = {1: '月', 2: '火', 3: '水', 4: '木', 5: '金', 6: '土', 7: '日'};
